///|
/// Lazy SpreadsheetML parsers for workbook index, shared strings, styles, and worksheets.

///|
priv struct WorkbookIndex {
  workbook_path : String
  sheets : ReadOnlyArray[@store.SheetState]
  shared_strings_path : String?
  styles_path : String?
  workbook_protected : Bool
  max_sheet_id : Int32
}

///|
priv struct ParsedSharedStrings {
  doc : @xml.XmlDocument
  entries : ReadOnlyArray[@store.SharedStringEntry]
  plain_text_index : Map[String, Int32]
  base_ref_count : Int32?
}

///|
priv struct ParsedWorksheet {
  doc : @xml.XmlDocument
  sheet : @store.SheetState
  initial_sst_indices : Map[@store.CellCoord, Int32?]
  cells_with_v : Map[@store.CellCoord, Bool]
  structural_summary : StructuralSheetSummary
}

///|
fn parse_workbook_index(
  opc : @opc.OpcPackage,
) -> WorkbookIndex raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let mut wb_path_opt : String? = None
  for rel in opc.root_relationships() {
    if rel.canonical_kind == OFFICE_DOC_REL && !rel.external {
      wb_path_opt = Some(rel.target)
      break
    }
  }
  guard wb_path_opt is Some(wb_path) else {
    raise @base.InvalidTarget(
      reason="missing officeDocument relationship in _rels/.rels",
    )
  }
  guard opc.has_part(wb_path) else {
    raise @base.InvalidTarget(
      reason="workbook part missing from OPC package: \{wb_path}",
    )
  }
  let doc = opc.read_xml(wb_path)
  @xml.check_document_must_understand(doc, supported)
  let root = doc.root()
  guard root.local_name == "workbook" &&
    root.canonical_namespace_uri() == SPREADSHEETML_NS else {
    raise @base.InvalidTarget(
      reason="invalid workbook root element <\{root.qualified_name}>",
    )
  }
  let rels = opc.relationships_for(wb_path)
  let rel_by_id : Map[String, @opc.Relationship] = Map([])
  let mut shared_strings_path : String? = None
  let mut styles_path : String? = None
  for rel in rels {
    rel_by_id[rel.id] = rel
    if !rel.external && rel.canonical_kind == SHARED_STRINGS_REL {
      guard opc.has_part(rel.target) else {
        raise @base.InvalidTarget(
          reason="sharedStrings target missing: \{rel.target}",
        )
      }
      shared_strings_path = Some(rel.target)
    } else if !rel.external && rel.canonical_kind == STYLES_REL {
      guard opc.has_part(rel.target) else {
        raise @base.InvalidTarget(reason="styles target missing: \{rel.target}")
      }
      styles_path = Some(rel.target)
    }
  }
  let mut workbook_protected = false
  if find_effective_child(doc, root.id, "workbookProtection", supported)
    is Some(prot_id) {
    let prot = doc.node(prot_id).unwrap()
    if is_xml_bool_true(prot.attribute("lockStructure")) ||
      is_xml_bool_true(prot.attribute("lockWindows")) {
      workbook_protected = true
    }
  }
  guard find_effective_child(doc, root.id, "sheets", supported)
    is Some(sheets_id) else {
    raise @base.InvalidTarget(reason="missing <sheets> in workbook XML")
  }
  let sheets : Array[@store.SheetState] = []
  let seen_names : Map[String, Bool] = Map([])
  let seen_ids : Map[Int32, Bool] = Map([])
  let mut next_node_id = 1UL
  let mut max_sheet_id = 0
  for cid in @xml.effective_children(doc, sheets_id, supported) {
    let node = doc.node(cid).unwrap()
    if node.local_name != "sheet" ||
      node.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    guard node.attribute("name") is Some(name) && !name.is_empty() else {
      raise @base.InvalidTarget(reason="missing sheet name in workbook XML")
    }
    let name_key = name.to_lower()
    guard !seen_names.contains(name_key) else {
      raise @base.InvalidTarget(reason="duplicate sheet name: \{name}")
    }
    seen_names[name_key] = true
    guard node.attribute("sheetId") is Some(sid_raw) else {
      raise @base.InvalidTarget(reason="missing sheetId for sheet '\{name}'")
    }
    let sheet_id = parse_non_negative_int(sid_raw, "sheetId")
    if sheet_id > max_sheet_id {
      max_sheet_id = sheet_id
    }
    guard !seen_ids.contains(sheet_id) else {
      raise @base.InvalidTarget(reason="duplicate sheetId: \{sheet_id}")
    }
    seen_ids[sheet_id] = true
    guard find_attr_canonical_ns(node, "id", REL_NS) is Some(rid) &&
      !rid.is_empty() else {
      raise @base.InvalidTarget(
        reason="missing r:id attribute for sheet '\{name}'",
      )
    }
    guard rel_by_id.get(rid) is Some(rel) && !rel.external else {
      raise @base.InvalidTarget(
        reason="invalid sheet relationship '\{rid}' for sheet '\{name}'",
      )
    }
    guard opc.has_part(rel.target) else {
      raise @base.InvalidTarget(
        reason="sheet part missing for sheet '\{name}': \{rel.target}",
      )
    }
    if rel.canonical_kind == CHARTSHEET_REL ||
      rel.canonical_kind == DIALOGSHEET_REL ||
      rel.canonical_kind == MACROSHEET_REL {
      // Non-worksheet sheet entries are skipped from editing and preserved verbatim on save.
      continue
    }
    guard rel.canonical_kind == WORKSHEET_REL else {
      raise @base.InvalidTarget(
        reason="unsupported sheet relationship kind '\{rel.canonical_kind}' for sheet '\{name}'",
      )
    }
    sheets.push(
      @store.SheetState::unloaded(
        id=@base.NodeId::new(next_node_id),
        sheet_id~,
        name~,
        part_path=rel.target,
      ),
    )
    next_node_id = next_node_id + 1UL
  }
  WorkbookIndex::{
    workbook_path: wb_path,
    sheets: ReadOnlyArray::from_array(sheets),
    shared_strings_path,
    styles_path,
    workbook_protected,
    max_sheet_id,
  }
}

///|
fn is_plain_text_si(
  doc : @xml.XmlDocument,
  si_node : @xml.XmlNode,
  text : String,
) -> Bool {
  if !si_node.attributes.is_empty() || si_node.children.length() != 1 {
    return false
  }
  let t_node = doc.node(si_node.children[0]).unwrap()
  if t_node.local_name != "t" ||
    t_node.canonical_namespace_uri() != SPREADSHEETML_NS ||
    !t_node.children.is_empty() {
    return false
  }
  for attr in t_node.attributes {
    if attr.local_name != "space" || attr.namespace_uri != XML_NS {
      return false
    }
  }
  if needs_xml_space_preserve(escape_xstring(text)) &&
    t_node.attribute("space", uri=XML_NS) != Some("preserve") {
    return false
  }
  true
}

///|
fn parse_shared_strings(
  opc : @opc.OpcPackage,
  path : String,
) -> ParsedSharedStrings raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let doc = opc.read_xml(path)
  @xml.check_document_must_understand(doc, supported)
  let root = doc.root()
  guard root.local_name == "sst" &&
    root.canonical_namespace_uri() == SPREADSHEETML_NS else {
    raise @base.InvalidTarget(
      reason="invalid sharedStrings root element <\{root.qualified_name}>",
    )
  }
  let base_ref_count : Int32? = match root.attribute("count") {
    Some(raw) => Some(parse_non_negative_int(raw, "sst.count"))
    None => None
  }
  let entries : Array[@store.SharedStringEntry] = []
  let plain_text_index : Map[String, Int32] = Map([])
  for cid in @xml.effective_children(doc, root.id, supported) {
    let node = doc.node(cid).unwrap()
    if node.local_name != "si" ||
      node.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    let idx = entries.length()
    let text = extract_text_item(doc, cid, supported)
    if is_plain_text_si(doc, node, text) && !plain_text_index.contains(text) {
      plain_text_index[text] = idx
    }
    let raw_si_xml = doc.raw_slice(cid).to_owned()
    entries.push(@store.SharedStringEntry::from_xml(text~, raw_si_xml~))
  }
  ParsedSharedStrings::{
    doc,
    entries: ReadOnlyArray::from_array(entries),
    plain_text_index,
    base_ref_count,
  }
}

///|
fn parse_styles_xf_locked(
  opc : @opc.OpcPackage,
  path : String,
) -> Array[Bool] raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let doc = opc.read_xml(path)
  @xml.check_document_must_understand(doc, supported)
  let root = doc.root()
  guard root.local_name == "styleSheet" &&
    root.canonical_namespace_uri() == SPREADSHEETML_NS else {
    raise @base.InvalidTarget(
      reason="invalid styleSheet root element <\{root.qualified_name}>",
    )
  }
  let result : Array[Bool] = []
  guard find_effective_child(doc, root.id, "cellXfs", supported) is Some(xfs_id) else {
    return result
  }
  for cid in @xml.effective_children(doc, xfs_id, supported) {
    let xf = doc.node(cid).unwrap()
    if xf.local_name != "xf" || xf.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    let mut locked = true
    if find_effective_child(doc, cid, "protection", supported) is Some(pid) {
      let prot = doc.node(pid).unwrap()
      if is_xml_bool_false(prot.attribute("locked")) {
        locked = false
      }
    }
    result.push(locked)
  }
  result
}

///|
fn parse_merge_cells(
  doc : @xml.XmlDocument,
  root_id : Int32,
  supported : Array[String],
) -> ReadOnlyArray[@store.MergeRange] raise @base.CoreError {
  guard find_effective_child(doc, root_id, "mergeCells", supported)
    is Some(mc_id) else {
    return ReadOnlyArray::from_array([])
  }
  let ranges : Array[@store.MergeRange] = []
  for cid in @xml.effective_children(doc, mc_id, supported) {
    let node = doc.node(cid).unwrap()
    if node.local_name != "mergeCell" ||
      node.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    guard node.attribute("ref") is Some(raw_ref) else { continue }
    let trimmed = raw_ref.trim().to_owned()
    if trimmed.is_empty() {
      continue
    }
    match trimmed.find(":") {
      Some(colon) => {
        let a = @store.CellCoord::parse_a1(trimmed[:colon].trim().to_owned())
        let b = @store.CellCoord::parse_a1(
          trimmed[colon + 1:].trim().to_owned(),
        )
        let mr = @store.MergeRange::new(a, b)
        if mr.start != mr.end {
          ranges.push(mr)
        }
      }
      None =>
        // Validate single-cell merge ref syntax and ignore degenerate 1x1 merge.
        ignore(@store.CellCoord::parse_a1(trimmed))
    }
  }
  ReadOnlyArray::from_array(ranges)
}

///|
fn parse_worksheet(
  opc : @opc.OpcPackage,
  sheet_state : @store.SheetState,
  ensure_shared_strings : () -> ReadOnlyArray[@store.SharedStringEntry] raise @base.CoreError,
  ensure_xf_locked : () -> Array[Bool] raise @base.CoreError,
) -> ParsedWorksheet raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let doc = opc.read_xml(sheet_state.part_path)
  @xml.check_document_must_understand(doc, supported)
  let root = doc.root()
  guard root.local_name == "worksheet" &&
    root.canonical_namespace_uri() == SPREADSHEETML_NS else {
    raise @base.InvalidTarget(
      reason="invalid worksheet root element <\{root.qualified_name}> in \{sheet_state.part_path}",
    )
  }
  let is_protected = match
    find_effective_child(doc, root.id, "sheetProtection", supported) {
    Some(sp_id) => is_xml_bool_true(doc.node(sp_id).unwrap().attribute("sheet"))
    None => false
  }
  let merge_ranges = parse_merge_cells(doc, root.id, supported)
  let xf_locked : Array[Bool] = if is_protected {
    ensure_xf_locked()
  } else {
    []
  }
  let mut cells = @immut_hashmap.HashMap::empty()
  let formulas : Array[(@store.CellCoord, @store.FormulaCell)] = []
  let initial_sst_indices : Map[@store.CellCoord, Int32?] = Map([])
  let cells_with_v : Map[@store.CellCoord, Bool] = Map([])
  let structural_summary = Ref(StructuralSheetSummary::empty())
  guard find_effective_child(doc, root.id, "sheetData", supported)
    is Some(sd_id) else {
    return ParsedWorksheet::{
      doc,
      sheet: sheet_state.with_loaded(
        cells,
        is_protected~,
        formulas=ReadOnlyArray::from_array([]),
        merge_ranges~,
      ),
      initial_sst_indices,
      cells_with_v,
      structural_summary: structural_summary.val,
    }
  }
  let sd_node = doc.node(sd_id).unwrap()
  for raw_rid in sd_node.children {
    let raw_row = doc.node(raw_rid).unwrap()
    if raw_row.canonical_namespace_uri() != SPREADSHEETML_NS ||
      raw_row.local_name != "row" {
      let detail = "sheet \{sheet_state.name} <sheetData> contains <\{raw_row.qualified_name}>"
      record_row_meta_flag(structural_summary, @store.MAX_ROW, detail)
      record_cell_ext_flag(
        structural_summary,
        @store.MAX_ROW,
        @store.MAX_COL,
        detail,
      )
    }
  }
  let shared_masters : Map[String, (@store.CellCoord, String)] = Map([])
  let pending_slaves : Array[
    (
      @store.CellCoord,
      String?,
      String,
      @store.CellValue,
      String?,
      Int32?,
      Int32?,
      Bool,
    ),
  ] = []
  let mut next_row = 1
  for rid in @xml.effective_children(doc, sd_id, supported) {
    let row_node = doc.node(rid).unwrap()
    if row_node.local_name != "row" ||
      row_node.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    let row_num = match row_node.attribute("r") {
      Some(r_raw) => parse_non_negative_int(r_raw, "row.r")
      None => next_row
    }
    next_row = row_num + 1
    inspect_row_for_structural_summary(
      doc,
      row_node,
      row_num,
      sheet_state.name,
      structural_summary,
    )
    let mut next_col = 1
    for cid in @xml.effective_children(doc, rid, supported) {
      let c_node = doc.node(cid).unwrap()
      if c_node.local_name != "c" ||
        c_node.canonical_namespace_uri() != SPREADSHEETML_NS {
        continue
      }
      let coord = match c_node.attribute("r") {
        Some(a1) => @store.CellCoord::parse_a1(a1)
        None => @store.CellCoord::new(row=row_num, col=next_col)
      }
      next_col = coord.col + 1
      inspect_cell_for_structural_summary(
        doc,
        c_node,
        coord,
        sheet_state.name,
        structural_summary,
      )
      let style_index : Int32? = match c_node.attribute("s") {
        Some(s_raw) => Some(parse_non_negative_int(s_raw, "c.s"))
        None => None
      }
      let locked = if is_protected {
        match style_index {
          Some(si) =>
            if si >= 0 && si < xf_locked.length() {
              xf_locked[si]
            } else {
              true
            }
          None => true
        }
      } else {
        true
      }
      let f_node_opt = find_effective_child(doc, cid, "f", supported)
      let v_node_opt = find_effective_child(doc, cid, "v", supported)
      let is_node_opt = find_effective_child(doc, cid, "is", supported)
      let cell_type = c_node.attribute("t").unwrap_or("n")
      let v_text : String? = match v_node_opt {
        Some(vid) => {
          cells_with_v[coord] = true
          Some(doc.node(vid).unwrap().text)
        }
        None => None
      }
      let mut raw_number_text : String? = None
      let mut shared_string_index : Int32? = None
      let value : @store.CellValue = match cell_type {
        "s" =>
          match v_text {
            Some(raw_idx) => {
              let sst = ensure_shared_strings()
              let idx = parse_non_negative_int(raw_idx, "shared string index")
              guard idx >= 0 && idx < sst.length() else {
                raise @base.InvalidTarget(
                  reason="shared string index out of range: \{idx}",
                )
              }
              shared_string_index = Some(idx)
              @store.CellValue::Text(sst[idx].text)
            }
            None => @store.CellValue::Empty
          }
        "str" =>
          match v_text {
            Some(s) => @store.CellValue::Text(unescape_xstring(s))
            None => @store.CellValue::Empty
          }
        "d" =>
          match v_text {
            Some(d_raw) => @store.CellValue::Text(d_raw)
            None => @store.CellValue::Empty
          }
        "inlineStr" =>
          match is_node_opt {
            Some(is_id) =>
              @store.CellValue::Text(extract_text_item(doc, is_id, supported))
            None => @store.CellValue::Empty
          }
        "b" =>
          match v_text {
            Some(b_raw) =>
              @store.CellValue::Bool(
                parse_xml_bool_strict(b_raw.trim().to_owned()),
              )
            None => @store.CellValue::Empty
          }
        "e" =>
          match v_text {
            Some(e_raw) => @store.CellValue::Error(e_raw)
            None => @store.CellValue::Empty
          }
        "n" =>
          match v_text {
            Some(n_raw) =>
              if n_raw.trim().is_empty() {
                @store.CellValue::Empty
              } else {
                raw_number_text = Some(n_raw)
                @store.CellValue::Number(parse_finite_double(n_raw))
              }
            None => @store.CellValue::Empty
          }
        other =>
          raise @base.InvalidTarget(
            reason="unsupported SpreadsheetML cell type '\{other}' at \{coord.to_a1()}",
          )
      }
      let formula : @store.FormulaCell? = match f_node_opt {
        Some(fid) => {
          let f_node = doc.node(fid).unwrap()
          let f_type = f_node.attribute("t")
          let f_ref = f_node.attribute("ref")
          let f_si = f_node.attribute("si")
          let f_expr = f_node.text
          let raw_f_xml = doc.raw_slice(fid).to_owned()
          if f_type == Some("shared") && f_expr.trim().is_empty() {
            pending_slaves.push(
              (
                coord, f_si, raw_f_xml, value, raw_number_text, style_index, shared_string_index,
                locked,
              ),
            )
            None
          } else {
            if f_type == Some("shared") && f_si is Some(si) {
              shared_masters[si] = (coord, f_expr)
            }
            let unresolved = f_type == Some("array") ||
              f_type == Some("dataTable")
            // Store raw `ref` unexpanded; callers validate via `checked_rect_area` + `DynamicArrayBudget`.
            let fc = @store.FormulaCell::from_xml(
              expr=f_expr,
              raw_f_xml~,
              cached_value=value,
              unresolved_override=unresolved,
              formula_type=f_type,
              array_ref=f_ref,
            )
            formulas.push((coord, fc))
            Some(fc)
          }
        }
        None => None
      }
      initial_sst_indices[coord] = shared_string_index
      cells = cells.insert(
        coord,
        @store.CellRecord::new(
          coord~,
          value~,
          raw_number_text~,
          formula~,
          style_index~,
          shared_string_index~,
          locked~,
          dirty=false,
        ),
      )
    }
  }
  for slave in pending_slaves {
    let (
      coord,
      f_si,
      raw_f_xml,
      value,
      raw_number_text,
      style_index,
      shared_string_index,
      locked,
    ) = slave
    let fc = match f_si {
      Some(si) =>
        match shared_masters.get(si) {
          Some((master_coord, master_expr)) =>
            @store.FormulaCell::from_shared_master(
              master_expr~,
              master_coord~,
              slave_coord=coord,
              raw_f_xml~,
              cached_value=value,
            )
          None =>
            @store.FormulaCell::from_xml(
              expr="",
              raw_f_xml~,
              cached_value=value,
              unresolved_override=true,
            )
        }
      None =>
        @store.FormulaCell::from_xml(
          expr="",
          raw_f_xml~,
          cached_value=value,
          unresolved_override=true,
        )
    }
    formulas.push((coord, fc))
    cells = cells.insert(
      coord,
      @store.CellRecord::new(
        coord~,
        value~,
        raw_number_text~,
        formula=Some(fc),
        style_index~,
        shared_string_index~,
        locked~,
        dirty=false,
      ),
    )
  }
  ParsedWorksheet::{
    doc,
    sheet: sheet_state.with_loaded(
      cells,
      is_protected~,
      formulas=ReadOnlyArray::from_array(formulas),
      merge_ranges~,
    ),
    initial_sst_indices,
    cells_with_v,
    structural_summary: structural_summary.val,
  }
}
