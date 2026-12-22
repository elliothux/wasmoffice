///|
fn SparseScanState::observe_row(
  self : SparseScanState,
  row : Bytes,
  row_num : Int32,
  sml_prefixes~ : Set[String] = Set([]),
) -> Unit raise @failure.Failure {
  if row_num > self.max_row {
    self.max_row = row_num
  }
  if row_num <= self.prev_observed_row {
    self.has_unsorted_coords = true
  }
  self.prev_observed_row = row_num
  guard tag_end(row, 0) is Some(row_open_end) else { return }
  let row_scope = scope_sml_prefixes(row, 1, row_open_end, sml_prefixes)
  let row_tag_bytes = @utf8.encode(tag_token(row, 0)).length()
  if row_tag_bytes > self.max_row_tag_bytes {
    self.max_row_tag_bytes = row_tag_bytes
  }
  for p in row_scope {
    let p_bytes = @utf8.encode(p).length()
    if p_bytes > self.max_cell_prefix_bytes {
      self.max_cell_prefix_bytes = p_bytes
    }
  }
  if row_open_end >= 2 && row[row_open_end - 2] == b'/' {
    return
  }
  let has_formula = find_from(row, b"<f", row_open_end) is Some(_) ||
    find_from(row, b":f", row_open_end) is Some(_)
  let has_shared = find_from(row, b"\"s\"", row_open_end) is Some(_) ||
    find_from(row, b"'s'", row_open_end) is Some(_) ||
    find_from(row, b"&#", row_open_end) is Some(_)
  if !has_formula && !has_shared {
    // Fast path: skip comments/PI/CDATA and track direct-child <c> max column + coord order.
    let mut cursor = row_open_end
    let mut prev_col = 0
    let mut depth = 0
    while cursor < row.length() {
      guard find_from(row, b"<", cursor) is Some(lt) else { break }
      guard complete_markup_end(row, lt) is Some(te) else { break }
      if starts_with(row, lt, b"<!--") ||
        starts_with(row, lt, b"<?") ||
        starts_with(row, lt, b"<![CDATA[") {
        cursor = te
        continue
      }
      if starts_with(row, lt, b"</") {
        if depth == 0 {
          break
        }
        depth -= 1
        cursor = te
        continue
      }
      if depth == 0 && is_cell_start(row, lt) {
        if !row_scope.is_empty() && !is_sml_tag(row, lt, te, row_scope) {
          if !(te >= 2 && row[te - 2] == b'/') {
            depth += 1
          }
          cursor = te
          continue
        }
        if tag_prefix_of(tag_token(row, lt)) is Some(cp) {
          let cp_bytes = @utf8.encode(cp).length()
          if cp_bytes > self.max_cell_prefix_bytes {
            self.max_cell_prefix_bytes = cp_bytes
          }
        }
        if find_from_until(row, b"xmlns", lt + 1, te) is Some(_) {
          let cell_scope = scope_sml_prefixes(row, lt + 1, te, row_scope)
          for p in cell_scope {
            let p_bytes = @utf8.encode(p).length()
            if p_bytes > self.max_cell_prefix_bytes {
              self.max_cell_prefix_bytes = p_bytes
            }
          }
        }
        let col = parse_cell_column(row[lt:te].to_owned(), prev_col)
        if col <= prev_col {
          self.has_unsorted_coords = true
        }
        prev_col = col
        if col > self.max_col {
          self.max_col = col
        }
        if !(te >= 2 && row[te - 2] == b'/') {
          depth += 1
        }
      } else if !(te >= 2 && row[te - 2] == b'/') {
        depth += 1
      }
      cursor = te
    }
    return
  }
  let mut cursor = row_open_end
  let mut prev_col = 0
  let mut depth = 0
  while cursor < row.length() {
    guard find_from(row, b"<", cursor) is Some(lt) else { break }
    guard complete_markup_end(row, lt) is Some(m_end) else {
      self.scan_error = "Unterminated markup inside row during sparse scan"
      return
    }
    if starts_with(row, lt, b"<!--") ||
      starts_with(row, lt, b"<?") ||
      starts_with(row, lt, b"<![CDATA[") {
      cursor = m_end
      continue
    }
    if starts_with(row, lt, b"</") {
      if depth == 0 {
        break
      }
      depth -= 1
      cursor = m_end
      continue
    }
    if depth == 0 && is_cell_start(row, lt) {
      if !row_scope.is_empty() && !is_sml_tag(row, lt, m_end, row_scope) {
        if !(m_end >= 2 && row[m_end - 2] == b'/') {
          depth += 1
        }
        cursor = m_end
        continue
      }
      guard cell_element_end(row, lt) is Some(end) else {
        self.scan_error = "Unterminated cell element during sparse scan"
        return
      }
      let raw_cell = row[lt:end].to_owned()
      let col = parse_cell_column(raw_cell, prev_col)
      if col <= prev_col {
        self.has_unsorted_coords = true
      }
      prev_col = col
      if col > self.max_col {
        self.max_col = col
      }
      guard tag_end(raw_cell, 0) is Some(open_end) else {
        cursor = end
        continue
      }
      let cell_scope = scope_sml_prefixes(raw_cell, 1, open_end, row_scope)
      if tag_prefix_of(tag_token(raw_cell, 0)) is Some(cp) {
        let cp_bytes = @utf8.encode(cp).length()
        if cp_bytes > self.max_cell_prefix_bytes {
          self.max_cell_prefix_bytes = cp_bytes
        }
      }
      for p in cell_scope {
        let p_bytes = @utf8.encode(p).length()
        if p_bytes > self.max_cell_prefix_bytes {
          self.max_cell_prefix_bytes = p_bytes
        }
      }
      let attrs = scan_tag_attributes(raw_cell, 1, open_end)
      let mut has_cm = false
      let mut has_unknown_attr = false
      let mut is_shared_str = false
      for (name, val, _) in attrs {
        if name == "xmlns" || name.has_prefix("xmlns:") {
          continue
        }
        match name {
          "r" | "s" => ()
          "t" => if val == "s" { is_shared_str = true }
          "cm" => has_cm = true
          _ => has_unknown_attr = true
        }
      }
      let self_closing = open_end >= 2 && raw_cell[open_end - 2] == b'/'
      let check_formula = find_from(raw_cell, b"<f", 0) is Some(_) ||
        find_from(raw_cell, b":f", 0) is Some(_)
      if !self_closing && (check_formula || is_shared_str) {
        let qname = tag_token(raw_cell, 0)
        let cell_prefix = match qname.find(":") {
          Some(i) => qname[:i + 1].to_owned()
          None => ""
        }
        let close_start = closing_tag_start(raw_cell, open_end, qname)
        let children = collect_cell_children(raw_cell, open_end, close_start)
        let mut f_src : String? = None
        let mut is_array = has_cm
        let mut is_shared_group = false
        let mut shared_si : String? = None
        let mut shared_ref : String? = None
        let mut has_unknown_child = false
        for (child_qname, local_name, slice) in children {
          if child_qname.has_prefix("#") {
            continue
          }
          if !is_spreadsheet_child(
              child_qname,
              slice,
              cell_prefix,
              sml_prefixes=cell_scope,
            ) {
            has_unknown_child = true
            continue
          }
          match local_name {
            "f" => {
              let child_bytes = slice.to_owned()
              if tag_end(child_bytes, 0) is Some(fte) {
                for (an, av, _) in scan_tag_attributes(child_bytes, 1, fte) {
                  if an == "t" {
                    if av == "array" {
                      is_array = true
                    } else if av == "shared" {
                      is_shared_group = true
                    } else if av != "normal" {
                      has_unknown_child = true
                    }
                  } else if an == "si" {
                    shared_si = Some(av)
                  } else if an == "ref" {
                    shared_ref = Some(av)
                  }
                }
                if !(fte >= 2 && child_bytes[fte - 2] == b'/') {
                  let fq = tag_token(child_bytes, 0)
                  let fe = closing_tag_start(child_bytes, fte, fq)
                  if fe >= fte {
                    f_src = Some(extract_element_text(child_bytes[fte:fe]))
                  }
                } else {
                  f_src = Some("")
                }
              }
            }
            "v" =>
              if is_shared_str {
                let cb = slice.to_owned()
                if tag_end(cb, 0) is Some(vte) &&
                  !(vte >= 2 && cb[vte - 2] == b'/') {
                  let vq = tag_token(cb, 0)
                  let ve = closing_tag_start(cb, vte, vq)
                  if ve > vte &&
                    !extract_element_text(cb[vte:ve]).trim().is_empty() {
                    self.shared_refs += 1
                  }
                }
              }
            "is" | "extLst" => ()
            _ => has_unknown_child = true
          }
        }
        if f_src is Some(source) {
          if is_shared_group && source.is_empty() {
            self.has_shared_formulas = true
            cursor = end
            continue
          }
          if is_shared_group {
            self.has_shared_formulas = true
          }
          if self.formula_source_units <= 1048576 {
            self.formula_source_units += source.length()
          }
          if self.formula_source_units > 1048576 {
            self.scan_error = "Workbook formula source budget exceeded"
            self.formulas.clear()
            self.shared_anchors.clear()
            self.formula_bytes = 0
          } else if self.scan_error.is_empty() && !self.has_formula_overflow {
            let entry_bytes = source.length() * 2 + 48
            if self.formulas.length() >= 32768 ||
              self.formula_bytes + entry_bytes > 4194304 {
              self.has_formula_overflow = true
              self.formulas.clear()
              self.formula_bytes = 0
            } else {
              if is_shared_group &&
                !source.is_empty() &&
                shared_si is Some(si_text) &&
                shared_ref is Some(ref_text) &&
                self.shared_anchors.length() < 4096 {
                let parsed_si = @string.parse_int(si_text) catch { _ => -1 }
                if parsed_si >= 0 {
                  let parsed_ref : Range? = Some(Range::parse(ref_text)) catch {
                    _ => None
                  }
                  if parsed_ref is Some(range) {
                    let anchor : Address = { row: row_num, column: col, }
                    if !self.shared_anchors.contains(parsed_si) &&
                      range.contains(anchor) &&
                      (range.bottom - range.top + 1).to_int64() *
                      (range.right - range.left + 1).to_int64() <=
                      4096L {
                      self.shared_anchors[parsed_si] = (anchor, range, source)
                    }
                  }
                }
              }
              self.formulas.push({
                address: { row: row_num, column: col, },
                source,
                is_array,
                is_shared_group,
                has_unknown_markup: has_unknown_attr || has_unknown_child,
              })
              self.formula_bytes += entry_bytes
            }
          }
        }
      }
      cursor = end
      continue
    }
    if !(m_end >= 2 && row[m_end - 2] == b'/') {
      depth += 1
    }
    cursor = m_end
  }
}

///|
fn unescape_xml(s : String) -> String raise @failure.Failure {
  if !s.contains("&") {
    return s
  }
  let sb = StringBuilder()
  let len = s.length()
  let mut i = 0
  let mut seg_start = 0
  while i < len {
    if s[i] == '&'.to_int().to_uint16() {
      let mut semi = -1
      let limit = (i + 16).min(len)
      for j in (i + 1)..<limit {
        if s[j] == ';'.to_int().to_uint16() {
          semi = j
          break
        }
      }
      if semi > i + 1 {
        let ent = s[i + 1:semi].to_owned()
        let replacement : Char? = match ent {
          "lt" => Some('<')
          "gt" => Some('>')
          "amp" => Some('&')
          "quot" => Some('"')
          "apos" => Some('\'')
          _ if ent.has_prefix("#x") || ent.has_prefix("#X") => {
            let code = @string.parse_int(ent[2:], radix=16) catch { _ => -1 }
            if code >= 0 && code <= 0x10FFFF {
              guard code.to_char() is Some(ch) else {
                @failure.reject("malformed-xlsx", "Invalid XML character ref")
              }
              Some(ch)
            } else {
              None
            }
          }
          _ if ent.has_prefix("#") => {
            let code = @string.parse_int(ent[1:], radix=10) catch { _ => -1 }
            if code >= 0 && code <= 0x10FFFF {
              guard code.to_char() is Some(ch) else {
                @failure.reject("malformed-xlsx", "Invalid XML character ref")
              }
              Some(ch)
            } else {
              None
            }
          }
          _ => None
        }
        if replacement is Some(ch) {
          if i > seg_start {
            sb.write_string(s[seg_start:i].to_owned())
          }
          sb.write_char(ch)
          i = semi + 1
          seg_start = i
          continue
        }
      }
    }
    i += 1
  }
  if seg_start < len {
    sb.write_string(s[seg_start:].to_owned())
  }
  sb.to_string()
}

///|
/// Returns true only when `expr` is strictly scalar (cannot spill) and
/// supported by `sparse_eval_expr`.
fn sparse_scalar_supported(expr : Expression) -> Bool {
  match expr {
    Constant(_) | Reference(_, _, None) => true
    Unary(op, arg) =>
      ["+", "-", "%"].contains(op) && sparse_scalar_supported(arg)
    Binary(op, left, right) =>
      ["+", "-", "*", "/", "^", "&", "=", "<>", "<", "<=", ">", ">="].contains(
        op,
      ) &&
      sparse_scalar_supported(left) &&
      sparse_scalar_supported(right)
    Function(name, args) =>
      match name {
        "SUM" | "AVERAGE" | "MIN" | "MAX" | "COUNT" | "COUNTA" | "PRODUCT" =>
          args.all(arg => {
            match arg {
              Reference(_, _, Some(_)) => true
              _ => sparse_scalar_supported(arg)
            }
          })
        "IF"
        | "IFERROR"
        | "IFNA"
        | "ABS"
        | "INT"
        | "ISBLANK"
        | "ISNUMBER"
        | "ISTEXT" => args.all(sparse_scalar_supported)
        _ => false
      }
    _ => false
  }
}

///|
fn Session::ensure_sparse_audit(
  self : Session,
  sheet_index : Int32,
) -> SparseAudit raise @failure.Failure {
  let sheet = self.sheets[sheet_index]
  if sheet.sparse_audit is Some(audit) && self.row_blocks_complete() {
    return audit
  }
  guard self.row_blocks is Some(blocks) && blocks.part == sheet.id else {
    @failure.reject(
      "invalid-operation", "Sparse audit requires active row blocks",
    )
  }
  // Finish bounded scan over <sheetData> WITHOUT materializing the sheet.
  while !blocks.complete {
    blocks.pull()
  }
  if blocks.scan_state.formula_source_units > 1048576 {
    @failure.reject("limit-exceeded", "Workbook formula source budget exceeded")
  }
  let meta_doc = match
    blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes) {
    Some(doc) => doc
    None => {
      let fallback : SparseAudit = {
        formulas: [],
        cross_sheet_formulas: [],
        requires_full_check: true,
        point_cache: Map([]),
        unsupported_points: Set([]),
      }
      self.sheets[sheet_index] = {
        ..self.sheets[sheet_index],
        sparse_audit: Some(fallback),
      }
      return fallback
    }
  }
  let meta_sheet = Sheet::read(
    sheet.id,
    sheet.name,
    sheet.state,
    meta_doc,
    self.strings,
    self.styles.length(),
  )
  // Apply audited worksheet metadata onto the active sheet without losing resident cells, edits, or row heights/hidden flags.
  let updated_sheet : Sheet = {
    ..sheet,
    locked: meta_sheet.locked,
    protection_reason: meta_sheet.protection_reason,
    merges: meta_sheet.merges,
    has_validation_markup: meta_sheet.has_validation_markup,
    has_hyperlink_markup: meta_sheet.has_hyperlink_markup,
    has_conditional_markup: meta_sheet.has_conditional_markup,
    has_reference_markup: meta_sheet.has_reference_markup,
    column_styles: meta_sheet.column_styles,
    frozen: meta_sheet.frozen,
    view: meta_sheet.view,
    zoom_scale: meta_sheet.zoom_scale,
    sparklines: meta_sheet.sparklines,
  }
  self.sheets[sheet_index] = updated_sheet
  let mut requires_full_check = false
  if !blocks.scan_state.scan_error.is_empty() ||
    blocks.scan_state.has_unsorted_coords ||
    blocks.scan_state.has_shared_formulas ||
    blocks.scan_state.has_formula_overflow {
    requires_full_check = true
  }
  if !self.read_only.is_empty() {
    requires_full_check = true
  }
  let meta_tree = Tree::new(meta_doc)
  let root = meta_tree.root("worksheet")
  let has_cf = !meta_tree.all(root.id, "conditionalFormatting").is_empty()
  let has_ext_rule = meta_doc
    .nodes()
    .iter()
    .any(node => {
      node.name == "ext" &&
      node
      .attribute("uri")
      .map(uri => {
        let lower = uri.to_lower()
        lower.contains("validation") ||
        lower.contains("conditional") ||
        lower.contains("sparkline")
      })
      .unwrap_or(false)
    })
  if has_cf || has_ext_rule || updated_sheet.has_reference_markup {
    requires_full_check = true
  }
  if !updated_sheet.sparklines.items.is_empty() {
    requires_full_check = true
  }
  if !meta_tree.all(root.id, "tableParts").is_empty() ||
    !meta_tree.all(root.id, "drawing").is_empty() ||
    !meta_tree.all(root.id, "autoFilter").is_empty() {
    requires_full_check = true
  }
  let wb_tree = Tree::new(self.workbook)
  let wb_root = wb_tree.root("workbook")
  if !wb_tree.all(wb_root.id, "definedNames").is_empty() ||
    wb_tree.one(wb_root.id, "calcPr").bind(n => n.attribute("calcMode")) ==
    Some("manual") ||
    !self.external_links.is_empty() {
    requires_full_check = true
  }
  // Check workbook-level charts and pivot tables before allowing sparse edits.
  if !self.pivot_locations().is_empty() ||
    self
    .relationships()
    .iter()
    .any(link => {
      !link.external &&
      (
        link.kind == relationship_uri + "chart" ||
        link.kind == relationship_uri + "pivotTable"
      )
    }) {
    requires_full_check = true
  }
  // Check other sheets for pivots/charts or cross-sheet formulas referencing this sheet.
  for other_idx in 0..<self.sheets.length() {
    if other_idx == sheet_index {
      continue
    }
    let other = self.sheets[other_idx]
    if other.deferred && other.cells.is_empty() {
      self.load_deferred_sheet(other_idx)
    }
  }
  let work = self.formula_work()
  let mut tokens = 0
  let mut references = 0
  let formulas : Array[SparseFormula] = []
  if !requires_full_check {
    for scanned in blocks.scan_state.formulas {
      work.spend()
      if scanned.is_array ||
        scanned.is_shared_group ||
        scanned.has_unknown_markup {
        requires_full_check = true
        break
      }
      tokens += scanned.source.length()
      guard tokens <= 1048576 else {
        @failure.reject(
          "limit-exceeded", "Workbook formula source budget exceeded",
        )
      }
      let expr = parse_formula(scanned.source) catch {
        _ => {
          requires_full_check = true
          break
        }
      }
      if expr.contains_volatile() || !sparse_scalar_supported(expr) {
        requires_full_check = true
        break
      }
      let deps : Array[Dependency] = []
      let ok = try {
        expr.dependencies(self.sheets, sheet_index, work, deps, 0)
        true
      } catch {
        @failure.Failure(code="limit-exceeded", ..) as err => raise err
        _ => false
      }
      if !ok {
        requires_full_check = true
        break
      }
      references += deps.length()
      guard references <= 32768 else {
        @failure.reject(
          "limit-exceeded", "Workbook formula reference budget exceeded",
        )
      }
      formulas.push({
        address: scanned.address,
        source: scanned.source,
        expression: expr,
        dependencies: deps,
      })
    }
  }
  let cross_sheet_formulas : Array[(Int32, SparseFormula)] = []
  if !requires_full_check {
    for other_idx in 0..<self.sheets.length() {
      if other_idx == sheet_index {
        continue
      }
      let other = self.sheets[other_idx]
      if other.is_chart() {
        requires_full_check = true
        break
      }
      for cell in other.cells.values() {
        work.spend()
        guard cell.formula is Some(source) else { continue }
        if cell.dynamic_range is Some(_) ||
          cell.legacy_array_range is Some(_) ||
          cell.group is Some(_) ||
          cell.read_only.has_prefix("Unsupported formula") {
          requires_full_check = true
          break
        }
        tokens += source.length()
        guard tokens <= 1048576 else {
          @failure.reject(
            "limit-exceeded", "Workbook formula source budget exceeded",
          )
        }
        let expr = parse_formula(source) catch {
          _ => {
            requires_full_check = true
            break
          }
        }
        if expr.contains_volatile() || !sparse_scalar_supported(expr) {
          requires_full_check = true
          break
        }
        let deps : Array[Dependency] = []
        let ok = try {
          expr.dependencies(self.sheets, other_idx, work, deps, 0)
          true
        } catch {
          @failure.Failure(code="limit-exceeded", ..) as err => raise err
          _ => false
        }
        if !ok {
          requires_full_check = true
          break
        }
        references += deps.length()
        guard references <= 32768 else {
          @failure.reject(
            "limit-exceeded", "Workbook formula reference budget exceeded",
          )
        }
        cross_sheet_formulas.push(
          (
            other_idx,
            {
              address: cell.address,
              source,
              expression: expr,
              dependencies: deps,
            },
          ),
        )
      }
      if requires_full_check {
        break
      }
    }
  }
  let audit : SparseAudit = {
    formulas,
    cross_sheet_formulas,
    requires_full_check,
    point_cache: Map([]),
    unsupported_points: Set([]),
  }
  let updated = { ..self.sheets[sheet_index], sparse_audit: Some(audit), }
  self.sheets[sheet_index] = updated
  if blocks.installed_version != blocks.window_version {
    self.install_row_window(full=false)
  }
  blocks.audit_resident_bytes = sparse_audit_bytes(audit, updated)
  blocks.record_metrics()
  audit
}

///|
/// Validates all candidate cell values against worksheet data validations
/// using one shared FormulaWork budget and first-match `seen` precedence.
/// Returns `false` when a matching rule depends on other cells of the sparse
/// sheet or on formulas whose dependencies cannot be proven complete.
fn Session::validate_sparse_inputs(
  self : Session,
  sheet_index : Int32,
  deltas : Array[SparseHistoryDelta],
  candidate_sheets : Array[Sheet],
  candidate_values : Map[(Int32, Address), Value],
  accept_warnings : Bool,
) -> Bool raise @failure.Failure {
  let sheet = candidate_sheets[sheet_index]
  if !sheet.has_validation_markup || deltas.is_empty() {
    return true
  }
  guard self.row_blocks is Some(blocks) && blocks.part == sheet.id else {
    return false
  }
  guard blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes)
    is Some(meta_doc) else {
    return false
  }
  let work = self.formula_work()
  let tree = Tree::sheet_metadata(meta_doc, ["dataValidations"])
  for node in meta_doc.nodes() {
    work.spend()
    guard !(["dataValidation", "dataValidations"].contains(node.name) &&
      node.uri != spreadsheet_uri) else {
      @failure.reject(
        "protected-content",
        "Extended data validation requires input validation support",
        part=sheet.id,
      )
    }
  }
  guard tree.one(tree.root("worksheet").id, "dataValidations")
    is Some(container) else {
    return true
  }
  let children = tree.children.get(container.id).unwrap_or([])
  guard children.length() <= 4096 &&
    children.all(n => n.uri == spreadsheet_uri && n.name == "dataValidation") else {
    @failure.reject(
      "protected-content",
      "Unknown or excessive data validations",
      part=sheet.id,
    )
  }
  let sorted_deltas : Array[(String, SparseHistoryDelta)] = []
  for delta in deltas {
    sorted_deltas.push((delta.address.name(), delta))
  }
  sorted_deltas.sort_by((a, b) => a.0.compare(b.0))
  let calc = Calculation::{
    manual: false,
    iteration: IterationSettings::read(self.workbook),
    components: Map([]),
    circular_cells: Set([]),
    iteration_exhausted: Set([]),
    calendar_date: work.calendar_date,
    graph_work: 0,
    names: work.names,
    sources: Map([]),
    external_uses: Map([]),
    expressions: Map([]),
    volatile_cells: [],
    dependencies: Map([]),
    spill_edges: Map([]),
    point_dependents: None,
    spills: SpillState::new(),
    imported_spills: Map([]),
    values: candidate_values,
    changed_values: [],
    hyperlinks: Map([]),
    order: [],
    uncomputed: Map([]),
    guarded_ranges: Map([]),
    protected_visibility: false,
  }
  let seen : Map[String, Bool] = Map([])
  let mut warning : (String, String)? = None
  for node in children {
    work.spend()
    let ranges = clear_rule_ranges(node.attribute("sqref").unwrap_or(""))
    let matching : Array[(String, SparseHistoryDelta)] = []
    for pair in sorted_deltas {
      if ranges.any(range => {
          work.spend()
          range.contains(pair.1.address)
        }) {
        matching.push(pair)
      }
    }
    if matching.is_empty() {
      continue
    }
    let fresh : Array[SparseHistoryDelta] = []
    for (name, delta) in matching {
      if !seen.contains(name) {
        seen[name] = true
        fresh.push(delta)
      }
    }
    if fresh.is_empty() ||
      !flag(node, "showErrorMessage") ||
      node.attribute("type").unwrap_or("none") == "none" {
      continue
    }
    let rule = validation_rule(tree, node, ranges)
    let anchor = rule_anchor(rule.ranges, false)
    for delta in fresh {
      work.spend()
      let address = delta.address
      let exprs : Array[Expression] = [
        rule_expression(
          rule.first,
          anchor,
          address,
          candidate_sheets,
          sheet_index,
          work,
        ),
      ]
      if rule.kind != "list" &&
        rule.kind != "custom" &&
        (rule.operator == "between" || rule.operator == "notBetween") {
        exprs.push(
          rule_expression(
            rule.second,
            anchor,
            address,
            candidate_sheets,
            sheet_index,
            work,
          ),
        )
      }
      for expr in exprs {
        let deps : Array[Dependency] = []
        let ok = try {
          expr.dependencies(candidate_sheets, sheet_index, work, deps, 0)
          true
        } catch {
          @failure.Failure(code="limit-exceeded", ..) as err => raise err
          _ => false
        }
        if !ok {
          return false
        }
        for dep in deps {
          if dep.sheet == sheet_index {
            let only_self = dep.range.top == address.row &&
              dep.range.bottom == address.row &&
              dep.range.left == address.column &&
              dep.range.right == address.column
            if !only_self {
              return false
            }
          }
        }
      }
      let accepted = rule.accepts(
        delta.after_value,
        address,
        candidate_sheets,
        sheet_index,
        calc,
        work,
      ) catch {
        @failure.Failure(code="unsupported-formula", ..) => return false
        err => raise err
      }
      if accepted {
        continue
      }
      let message = sheet.name +
        "!" +
        address.name() +
        ": " +
        (if rule.style == "stop" {
          "Validation stopped: "
        } else {
          "Validation warning: "
        }) +
        rule.message
      if rule.style == "stop" {
        @failure.reject("validation-stop", message, part=sheet.id)
      }
      if warning is None {
        warning = Some((sheet.id, message))
      }
    }
  }
  if !accept_warnings && warning is Some((part, message)) {
    @failure.reject("validation-warning", message, part~)
  }
  true
}
