///|
/// Surgical workbook topology (`<sheets>`, `workbook.xml.rels`, `[Content_Types].xml`,
/// `<definedNames>`, chart `<c:f>`) updates and copied worksheet template cloning.

///|
const WORKSHEET_CONTENT_TYPE : String = "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"

///|
const EMPTY_WORKSHEET_XML : String = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>"

///|
priv struct CopiedSheetTemplate {
  doc : @xml.XmlDocument
  base_sheet : @store.SheetState
}

///|
fn strip_sheet_rel_elements_from_doc(
  doc : @xml.XmlDocument,
  supported : Array[String],
  strip_dimension : Bool,
) -> @xml.XmlDocument raise @base.CoreError {
  let root = doc.root()
  let patches : Array[@xml.XmlPatch] = []
  for cid in @xml.effective_children(doc, root.id, supported) {
    let node = doc.node(cid).unwrap()
    if node.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    match node.local_name {
      "dimension" if strip_dimension =>
        patches.push(
          @xml.XmlPatch::new(
            start=node.raw_start,
            end=node.raw_end,
            replacement="",
          ),
        )
      "tableParts"
      | "drawing"
      | "legacyDrawing"
      | "legacyDrawingHF"
      | "oleObjects"
      | "controls"
      | "picture" =>
        patches.push(
          @xml.XmlPatch::new(
            start=node.raw_start,
            end=node.raw_end,
            replacement="",
          ),
        )
      _ => ()
    }
  }
  if patches.is_empty() {
    return doc
  }
  let stripped = @xml.apply_text_patches(doc.source(), patches)
  @xml.XmlDocument::parse_bytes(@utf8.encode(stripped))
}

///|
/// Capture a copied worksheet XML template so `<cols>`, `<row ht="...">`, views,
/// margins, styles, and merges survive `copy_sheet` without mutating the source part.
pub fn XlsxContainer::register_copied_sheet_template(
  self : XlsxContainer,
  src_sheet : @store.SheetState,
  new_part_path : String,
) -> Unit raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let (src_doc, base_sheet, _) = self.prepare_sheet_xml_for_save(src_sheet)
  let cleaned_doc = strip_sheet_rel_elements_from_doc(
    src_doc,
    supported,
    src_sheet.has_structural_change(),
  )
  self.copied_templates[new_part_path] = CopiedSheetTemplate::{
    doc: cleaned_doc,
    base_sheet,
  }
}

///|
/// Compute the smallest positive unused `sheetId` across both initial workbook XML
/// (including non-worksheet sheets) and current `WorkbookState`.
pub fn XlsxContainer::next_sheet_id(
  self : XlsxContainer,
  state : @store.WorkbookState,
) -> Int32 {
  let mut max_id = self.initial_max_sheet_id
  let st_next = state.next_sheet_id()
  if st_next - 1 > max_id {
    max_id = st_next - 1
  }
  max_id + 1
}

///|
/// Allocate a fresh unused worksheet OPC part path (`xl/worksheets/sheetN.xml`).
pub fn XlsxContainer::allocate_sheet_part_path(
  self : XlsxContainer,
  state : @store.WorkbookState,
  preferred_id : Int32,
) -> String {
  let used : Map[String, Bool] = Map([])
  for p in self.opc.part_names() {
    used[p.to_lower()] = true
  }
  state.each_sheet((_, sh) => used[sh.part_path.to_lower()] = true)
  self.copied_templates.each((p, _) => used[p.to_lower()] = true)
  let mut n = if preferred_id >= 1 { preferred_id } else { 1 }
  for ;; {
    let candidate = "xl/worksheets/sheet\{n}.xml"
    if !used.contains(candidate.to_lower()) {
      return candidate
    }
    n += 1
  }
}

///|
fn XlsxContainer::prepare_sheet_xml_for_save(
  self : XlsxContainer,
  sheet : @store.SheetState,
) -> (@xml.XmlDocument, @store.SheetState, Bool) raise @base.CoreError {
  if self.parsed_sheets.get(sheet.part_path) is Some(parsed) {
    return (parsed.doc, parsed.sheet, false)
  }
  if self.copied_templates.get(sheet.part_path) is Some(tpl) {
    return (tpl.doc, tpl.base_sheet, true)
  }
  let empty_doc = @xml.XmlDocument::parse_bytes(
    @utf8.encode(EMPTY_WORKSHEET_XML),
  )
  let empty_base = @store.SheetState::empty_loaded(
    id=sheet.id,
    sheet_id=sheet.sheet_id,
    name=sheet.name,
    part_path=sheet.part_path,
  )
  (empty_doc, empty_base, true)
}

///|
fn build_full_sheet_dirty_records(
  base_sheet : @store.SheetState,
  target_sheet : @store.SheetState,
) -> Array[@store.CellRecord] {
  let out_map : Map[@store.CellCoord, @store.CellRecord] = Map([])
  base_sheet.each_cell((coord, _) => {
    if target_sheet.cell(coord) is None {
      out_map[coord] = @store.CellRecord::new(
        coord~,
        value=@store.CellValue::Empty,
        style_index=None,
        dirty=true,
      )
    }
  })
  target_sheet.each_cell((coord, rec) => {
    let unchanged = match base_sheet.cell(coord) {
      Some(b) =>
        b.value == rec.value &&
        b.style_index == rec.style_index &&
        b.locked == rec.locked &&
        b.formula == rec.formula
      None => false
    }
    if !unchanged || rec.dirty {
      out_map[coord] = @store.CellRecord::new(
        coord~,
        value=rec.value,
        raw_number_text=rec.raw_number_text,
        formula=rec.formula,
        style_index=rec.style_index,
        shared_string_index=rec.shared_string_index,
        locked=rec.locked,
        dirty=true,
      )
    }
  })
  let out : Array[@store.CellRecord] = []
  out_map.each((_, rec) => out.push(rec))
  out.sort_by((a, b) => Compare::compare(a.coord, b.coord))
  out
}

///|
fn map_axis_op_to_formula(op : @store.SheetAxisOp) -> @formula.AxisTransform? {
  match op {
    InsertRows(at~, count~) =>
      Some(@formula.AxisTransform::InsertRows(at~, count~))
    DeleteRows(at~, count~) =>
      Some(@formula.AxisTransform::DeleteRows(at~, count~))
    MoveRows(from~, count~, to~) =>
      Some(@formula.AxisTransform::MoveRows(from~, count~, to~))
    InsertCols(at~, count~) =>
      Some(@formula.AxisTransform::InsertCols(at~, count~))
    DeleteCols(at~, count~) =>
      Some(@formula.AxisTransform::DeleteCols(at~, count~))
    MoveCols(..) => None
  }
}

///|
fn replay_events_on_defined_name(
  expr : String,
  events : ReadOnlyArray[@store.SheetRefEvent],
  local_sheet_name : String?,
) -> (String, Bool) {
  let mut cur = expr.trim().to_owned()
  let mut cur_local = local_sheet_name
  let mut changed = false
  for ev in events {
    match ev {
      Rename(from~, to~) => {
        if cur_local is Some(ls) && @store.eq_sheet_name(ls, from) {
          cur_local = Some(to)
        }
        let (next, c) = @store.rewrite_formula_sheet_refs(cur, from, Some(to))
        if c {
          cur = next
          changed = true
        }
      }
      Delete(name~) => {
        let (next, c) = @store.rewrite_formula_sheet_refs(cur, name, None)
        if c {
          cur = next
          changed = true
        }
      }
      Axis(sheet_name~, op~) =>
        if map_axis_op_to_formula(op) is Some(t) {
          if @formula.parse_formula(cur) is Ok(ast) {
            let eff_owner = cur_local.unwrap_or("")
            let (next_ast, c) = ast.transform_axis(eff_owner, sheet_name, t)
            if c {
              cur = strip_leading_eq_formula(next_ast.to_formula_string())
              changed = true
            }
          }
        }
    }
  }
  (cur, changed)
}

///|
fn replay_events_on_chart_formula(
  expr : String,
  events : ReadOnlyArray[@store.SheetRefEvent],
) -> (String, Bool, Bool) {
  let mut cur = expr
  let mut changed = false
  let mut deleted = false
  for ev in events {
    match ev {
      Rename(from~, to~) => {
        let (next, c) = @store.rewrite_formula_sheet_refs(cur, from, Some(to))
        if c {
          cur = next
          changed = true
        }
      }
      Delete(name~) => {
        let (next, c) = @store.rewrite_formula_sheet_refs(cur, name, None)
        if c {
          cur = next
          changed = true
          deleted = true
        }
      }
      Axis(..) => ()
    }
  }
  (cur, changed, deleted)
}

///|
fn parse_numeric_rid(rid : String) -> Int32 {
  if rid.has_prefix("rId") && rid.length() > 3 {
    let n = Some(@string.parse_int(rid[3:])) catch { _ => None }
    match n {
      Some(v) if v >= 1 => v
      _ => 0
    }
  } else {
    0
  }
}

///|
fn rel_target_for_new_sheet(
  wb_rels : ReadOnlyArray[@opc.Relationship],
  part_path : String,
) -> String {
  let mut use_leading_xl = false
  for rel in wb_rels {
    if rel.canonical_kind == WORKSHEET_REL {
      if rel.target.has_prefix("xl/") {
        use_leading_xl = true
      }
      break
    }
  }
  if use_leading_xl {
    "/\{part_path}"
  } else if part_path.has_prefix("xl/") {
    part_path[3:].to_owned()
  } else {
    part_path
  }
}

///|
fn patch_sheet_element_name(
  raw_xml : String,
  node : @xml.XmlNode,
  new_name : String,
) -> String raise @base.CoreError {
  let escaped = @xml.escape_xml_attr(new_name)
  match node.find_attribute("name") {
    Some(attr) =>
      raw_xml[:attr.value_start - node.raw_start].to_owned() +
      escaped +
      raw_xml[attr.value_end - node.raw_start:].to_owned()
    None => raw_xml
  }
}

///|
fn XlsxContainer::collect_workbook_topology_updates(
  self : XlsxContainer,
  state : @store.WorkbookState,
  supported : Array[String],
  existing_wb_bytes : Bytes?,
  updates : Array[@opc.PartUpdate],
) -> Unit raise @base.CoreError {
  let init_sheets = self.initial_state.sheets_array()
  let cur_sheets = state.sheets_array()
  let events = state.sheet_ref_events()
  let mut topology_changed = init_sheets.length() != cur_sheets.length()
  if !topology_changed {
    for i in 0..<cur_sheets.length() {
      let a = init_sheets[i]
      let b = cur_sheets[i]
      if a.sheet_id != b.sheet_id ||
        a.name != b.name ||
        a.part_path != b.part_path {
        topology_changed = true
        break
      }
    }
  }
  if !topology_changed && events.is_empty() {
    return
  }
  let wb_doc = match existing_wb_bytes {
    Some(raw) => @xml.XmlDocument::parse_bytes(raw)
    None => self.opc.read_xml(self.workbook_path)
  }
  let wb_root = wb_doc.root()
  guard find_effective_child(wb_doc, wb_root.id, "sheets", supported)
    is Some(sheets_id) else {
    return
  }
  let sheets_node = wb_doc.node(sheets_id).unwrap()
  let (sh_prefix, sh_xmlns) = wb_doc.resolve_tag_context(
    sheets_id,
    SPREADSHEETML_NS,
    preferred_ns_uri=wb_root.namespace_uri,
  )
  let wb_rels = self.opc.relationships_for(self.workbook_path)
  let mut max_rid = 0
  let used_rids : Map[String, Bool] = Map([])
  for rel in wb_rels {
    used_rids[rel.id] = true
    let n = parse_numeric_rid(rel.id)
    if n > max_rid {
      max_rid = n
    }
  }
  // Index raw <sheet> entries (preserving non-worksheet sheets verbatim).
  let orig_raw_sheet_nodes : Array[@xml.XmlNode] = []
  let orig_node_by_sid : Map[Int32, @xml.XmlNode] = Map([])
  let old_raw_idx_by_sid : Map[Int32, Int32] = Map([])
  let orig_rid_by_sid : Map[Int32, String] = Map([])
  let orig_name_by_raw_idx : Array[String] = []
  for cid in @xml.effective_children(wb_doc, sheets_id, supported) {
    let snode = wb_doc.node(cid).unwrap()
    if snode.canonical_namespace_uri() != SPREADSHEETML_NS ||
      snode.local_name != "sheet" {
      continue
    }
    let raw_idx = orig_raw_sheet_nodes.length()
    orig_raw_sheet_nodes.push(snode)
    orig_name_by_raw_idx.push(snode.attribute("name").unwrap_or(""))
    if snode.attribute("sheetId") is Some(sid_raw) {
      let sid = parse_non_negative_int(sid_raw, "sheetId")
      orig_node_by_sid[sid] = snode
      old_raw_idx_by_sid[sid] = raw_idx
      if find_attr_canonical_ns(snode, "id", REL_NS) is Some(rid) {
        orig_rid_by_sid[sid] = rid
      }
    }
  }
  let cur_by_sid : Map[Int32, @store.SheetState] = Map([])
  for sh in cur_sheets {
    cur_by_sid[sh.sheet_id] = sh
  }
  let deleted_sids : Map[Int32, Bool] = Map([])
  let deleted_rids : Map[String, Bool] = Map([])
  for init_sh in init_sheets {
    if !cur_by_sid.contains(init_sh.sheet_id) {
      deleted_sids[init_sh.sheet_id] = true
      if orig_rid_by_sid.get(init_sh.sheet_id) is Some(rid) {
        deleted_rids[rid] = true
      }
      if self.opc.has_part(init_sh.part_path) {
        updates.push(@opc.PartUpdate::DeletePart(name=init_sh.part_path))
      }
      let sh_rels_path = @opc.rels_path_for_part(init_sh.part_path)
      if self.opc.has_part(sh_rels_path) {
        updates.push(@opc.PartUpdate::DeletePart(name=sh_rels_path))
      }
    }
  }
  let added_rels : Array[(String, String)] = []
  let new_sid_to_rid : Map[Int32, String] = Map([])
  for sh in cur_sheets {
    if !orig_rid_by_sid.contains(sh.sheet_id) {
      max_rid += 1
      while used_rids.contains("rId\{max_rid}") {
        max_rid += 1
      }
      let rid = "rId\{max_rid}"
      used_rids[rid] = true
      new_sid_to_rid[sh.sheet_id] = rid
      added_rels.push((rid, rel_target_for_new_sheet(wb_rels, sh.part_path)))
    }
  }
  // Build ordered <sheet> list preserving non-worksheet sheets at their original slots.
  let new_raw_idx_by_old_raw_idx : Map[Int32, Int32] = Map([])
  let sheets_buf = StringBuilder()
  let mut emitted_raw_idx = 0
  let mut ws_cursor = 0
  let emit_worksheet = (sh : @store.SheetState) => {
    match orig_node_by_sid.get(sh.sheet_id) {
      Some(snode) => {
        if old_raw_idx_by_sid.get(sh.sheet_id) is Some(old_idx) {
          new_raw_idx_by_old_raw_idx[old_idx] = emitted_raw_idx
        }
        let raw_slice = wb_doc.raw_slice(snode.id).to_owned()
        let patched_slice = if snode.attribute("name") != Some(sh.name) {
          patch_sheet_element_name(raw_slice, snode, sh.name)
        } else {
          raw_slice
        }
        sheets_buf.write_string(patched_slice)
      }
      None => {
        let rid = new_sid_to_rid[sh.sheet_id]
        let escaped_name = @xml.escape_xml_attr(sh.name)
        sheets_buf.write_string(
          "<\{sh_prefix}sheet\{sh_xmlns} name=\"\{escaped_name}\" sheetId=\"\{sh.sheet_id}\" r:id=\"\{rid}\"/>",
        )
      }
    }
    emitted_raw_idx += 1
  }
  for raw_idx in 0..<orig_raw_sheet_nodes.length() {
    let snode = orig_raw_sheet_nodes[raw_idx]
    let sid = parse_non_negative_int(
      snode.attribute("sheetId").unwrap_or("0"),
      "sheetId",
    )
    if !self.initial_sheet_parts.contains(sid) {
      new_raw_idx_by_old_raw_idx[raw_idx] = emitted_raw_idx
      sheets_buf.write_view(wb_doc.raw_slice(snode.id))
      emitted_raw_idx += 1
    } else if ws_cursor < cur_sheets.length() {
      emit_worksheet(cur_sheets[ws_cursor])
      ws_cursor += 1
    }
  }
  while ws_cursor < cur_sheets.length() {
    emit_worksheet(cur_sheets[ws_cursor])
    ws_cursor += 1
  }
  let wb_patches : Array[@xml.XmlPatch] = []
  if topology_changed {
    let new_sheets_xml = "<\{sheets_node.qualified_name}\{raw_attrs_str(wb_root, sheets_node)}>\{sheets_buf.to_string()}</\{sheets_node.qualified_name}>"
    wb_patches.push(
      @xml.XmlPatch::new(
        start=sheets_node.raw_start,
        end=sheets_node.raw_end,
        replacement=new_sheets_xml,
      ),
    )
  }
  // Patch <definedNames> for localSheetId remapping and Rename/Delete/Axis events.
  if find_effective_child(wb_doc, wb_root.id, "definedNames", supported)
    is Some(dn_parent) {
    for cid in @xml.effective_children(wb_doc, dn_parent, supported) {
      let node = wb_doc.node(cid).unwrap()
      if node.canonical_namespace_uri() != SPREADSHEETML_NS ||
        node.local_name != "definedName" {
        continue
      }
      let orig_local_idx = match node.attribute("localSheetId") {
        Some(raw) => parse_non_neg_int_opt(Some(raw))
        None => None
      }
      let mut drop_node = false
      let mut next_local_idx = orig_local_idx
      let local_sheet_name = match orig_local_idx {
        Some(li) =>
          if li >= 0 && li < orig_name_by_raw_idx.length() {
            match new_raw_idx_by_old_raw_idx.get(li) {
              Some(mapped) => next_local_idx = Some(mapped)
              None => drop_node = true
            }
            Some(orig_name_by_raw_idx[li])
          } else {
            None
          }
        None => None
      }
      if drop_node {
        wb_patches.push(
          @xml.XmlPatch::new(
            start=node.raw_start,
            end=node.raw_end,
            replacement="",
          ),
        )
        continue
      }
      if next_local_idx != orig_local_idx {
        if node.find_attribute("localSheetId") is Some(attr) &&
          next_local_idx is Some(nli) {
          wb_patches.push(
            @xml.XmlPatch::new(
              start=attr.value_start,
              end=attr.value_end,
              replacement=nli.to_string(),
            ),
          )
        }
      }
      if !events.is_empty() && !node.empty {
        let (next_expr, expr_changed) = replay_events_on_defined_name(
          node.text,
          events,
          local_sheet_name,
        )
        if expr_changed {
          wb_patches.push(wb_doc.replace_element_text_patch(cid, next_expr))
        }
      }
    }
  }
  if !wb_patches.is_empty() {
    if utf8_decl_patch(wb_doc) is Some(p) {
      wb_patches.push(p)
    }
    let next_wb_bytes = @utf8.encode(
      @xml.apply_text_patches(wb_doc.source(), wb_patches),
    )
    replace_or_push_update(
      updates,
      @opc.PartUpdate::SetPart(
        name=self.workbook_path,
        bytes=next_wb_bytes,
        content_type=None,
      ),
    )
  }
  // Patch xl/_rels/workbook.xml.rels when sheets were added or deleted.
  if !added_rels.is_empty() || !deleted_rids.is_empty() {
    let rels_path = @opc.rels_path_for_part(self.workbook_path)
    let rels_doc = self.opc.read_xml(rels_path)
    let rels_root = rels_doc.root()
    let rel_patches : Array[@xml.XmlPatch] = []
    for cid in rels_root.children {
      let rnode = rels_doc.node(cid).unwrap()
      if rnode.local_name == "Relationship" {
        if rnode.attribute("Id") is Some(rid) && deleted_rids.contains(rid) {
          rel_patches.push(
            @xml.XmlPatch::new(
              start=rnode.raw_start,
              end=rnode.raw_end,
              replacement="",
            ),
          )
        }
      }
    }
    if !added_rels.is_empty() {
      let (r_prefix, r_xmlns) = rels_doc.resolve_tag_context(
        rels_root.id,
        rels_root.canonical_namespace_uri(),
        preferred_ns_uri=rels_root.namespace_uri,
      )
      let add_buf = StringBuilder()
      for pair in added_rels {
        let escaped_t = @xml.escape_xml_attr(pair.1)
        add_buf.write_string(
          "<\{r_prefix}Relationship\{r_xmlns} Id=\"\{pair.0}\" Type=\"\{WORKSHEET_REL}\" Target=\"\{escaped_t}\"/>",
        )
      }
      rel_patches.push(
        @xml.XmlPatch::new(
          start=rels_root.closing_start,
          end=rels_root.closing_start,
          replacement=add_buf.to_string(),
        ),
      )
    }
    if !rel_patches.is_empty() {
      if utf8_decl_patch(rels_doc) is Some(p) {
        rel_patches.push(p)
      }
      let next_rels_bytes = @utf8.encode(
        @xml.apply_text_patches(rels_doc.source(), rel_patches),
      )
      updates.push(
        @opc.PartUpdate::SetPart(
          name=rels_path,
          bytes=next_rels_bytes,
          content_type=None,
        ),
      )
    }
  }
}

///|
fn raw_attrs_str(
  _root : @xml.XmlNode,
  node : @xml.XmlNode,
) -> String raise @base.CoreError {
  let out = StringBuilder()
  for attr in node.attributes {
    out.write_string(
      " \{attr.qualified_name}=\"\{@xml.escape_xml_attr(attr.value)}\"",
    )
  }
  out.to_string()
}

///|
fn replace_or_push_update(
  updates : Array[@opc.PartUpdate],
  update : @opc.PartUpdate,
) -> Unit {
  let target_name = match update {
    SetPart(name~, ..) => name
    DeletePart(name~) => name
  }
  let target_key = target_name.to_lower()
  for i in 0..<updates.length() {
    let cur_name = match updates[i] {
      SetPart(name~, ..) => name
      DeletePart(name~) => name
    }
    if cur_name.to_lower() == target_key {
      updates[i] = update
      return
    }
  }
  updates.push(update)
}

///|
fn find_update_bytes(updates : Array[@opc.PartUpdate], part : String) -> Bytes? {
  let key = part.to_lower()
  for u in updates {
    if u is SetPart(name~, bytes~, ..) && name.to_lower() == key {
      return Some(bytes)
    }
  }
  None
}

///|
fn XlsxContainer::patch_chart_sheet_refs(
  self : XlsxContainer,
  state : @store.WorkbookState,
  supported : Array[String],
  updates : Array[@opc.PartUpdate],
  skip_parts : Map[String, Bool],
) -> Unit raise @base.CoreError {
  let events = state.sheet_ref_events()
  if events.is_empty() {
    return
  }
  for part in self.opc.part_names() {
    if skip_parts.contains(part) || !is_chart_part(self.opc, part) {
      continue
    }
    let doc = self.opc.read_xml(part)
    let patches : Array[@xml.XmlPatch] = []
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
      let f_node = doc.node(f_id).unwrap()
      if f_node.empty {
        continue
      }
      let (next_expr, changed, deleted) = replay_events_on_chart_formula(
        f_node.text,
        events,
      )
      if changed {
        patches.push(doc.replace_element_text_patch(f_id, next_expr))
        if deleted {
          let cache_tag = if is_str { "strCache" } else { "numCache" }
          if find_chart_child(doc, node.id, cache_tag, supported)
            is Some(cache_id) {
            let cnode = doc.node(cache_id).unwrap()
            patches.push(
              @xml.XmlPatch::new(
                start=cnode.raw_start,
                end=cnode.raw_end,
                replacement="",
              ),
            )
          }
        }
      }
    }
    if !patches.is_empty() {
      if utf8_decl_patch(doc) is Some(p) {
        patches.push(p)
      }
      let bytes = @utf8.encode(@xml.apply_text_patches(doc.source(), patches))
      updates.push(
        @opc.PartUpdate::SetPart(name=part, bytes~, content_type=None),
      )
    }
  }
}
