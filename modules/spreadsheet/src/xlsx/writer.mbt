///|
/// Surgical XML serializers preserving untouched worksheet rows, cells, styles, formulas, and `<si>` entries.

///|
fn collect_extra_cell_attrs(
  cnode : @xml.XmlNode,
) -> String raise @base.CoreError {
  let out = StringBuilder()
  for ns in cnode.namespaces {
    let escaped_uri = @xml.escape_xml_attr(ns.uri)
    match ns.prefix {
      None => out.write_string(" xmlns=\"\{escaped_uri}\"")
      Some(prefix) => out.write_string(" xmlns:\{prefix}=\"\{escaped_uri}\"")
    }
  }
  for attr in cnode.attributes {
    if attr.namespace_uri.is_empty() &&
      (
        attr.local_name == "r" ||
        attr.local_name == "s" ||
        attr.local_name == "t"
      ) {
      continue
    }
    let escaped = @xml.escape_xml_attr(attr.value)
    out.write_string(" \{attr.qualified_name}=\"\{escaped}\"")
  }
  out.to_string()
}

///|
fn is_cell_value_payload_child(node : @xml.XmlNode) -> Bool {
  node.canonical_namespace_uri() == SPREADSHEETML_NS &&
  (node.local_name == "v" || node.local_name == "is" || node.local_name == "f")
}

///|
fn collect_preserved_cell_children(
  doc : @xml.XmlDocument,
  cnode : @xml.XmlNode,
) -> String raise @base.CoreError {
  let out = StringBuilder()
  for cid in cnode.children {
    let child = doc.node(cid).unwrap()
    if is_cell_value_payload_child(child) {
      continue
    }
    out.write_view(doc.raw_slice(cid))
  }
  out.to_string()
}

///|
fn existing_style_matches(cnode : @xml.XmlNode, style_index : Int32?) -> Bool {
  match (cnode.attribute("s"), style_index) {
    (None, None) => true
    (Some(raw), Some(si)) => raw.trim().to_owned() == si.to_string()
    _ => false
  }
}

///|
fn resolved_sst_index(
  record : @store.CellRecord,
  planned_sst_index : Map[String, Int32],
) -> Int32? {
  match record.value {
    Text(s) =>
      match record.shared_string_index {
        Some(idx) => Some(idx)
        None => planned_sst_index.get(s)
      }
    _ => None
  }
}

///|
fn try_fast_value_patch(
  doc : @xml.XmlDocument,
  cnode : @xml.XmlNode,
  record : @store.CellRecord,
  planned_sst_index : Map[String, Int32],
) -> @xml.XmlPatch? raise @base.CoreError {
  if !existing_style_matches(cnode, record.style_index) {
    return None
  }
  let existing_t = cnode.attribute("t")
  let raw_v_text = match record.value {
    Number(n) => {
      guard !n.is_nan() && !n.is_inf() else {
        raise @base.InvalidTarget(
          reason="cannot serialize non-finite cell number",
        )
      }
      if existing_t is Some(_) && existing_t != Some("n") {
        return None
      }
      if n == 0.0 {
        "0"
      } else {
        n.to_string()
      }
    }
    Bool(b) => {
      if existing_t != Some("b") {
        return None
      }
      if b {
        "1"
      } else {
        "0"
      }
    }
    Text(_) =>
      match resolved_sst_index(record, planned_sst_index) {
        Some(idx) => {
          if existing_t != Some("s") {
            return None
          }
          idx.to_string()
        }
        None => return None
      }
    Error(e) => {
      if existing_t != Some("e") {
        return None
      }
      e
    }
    Empty => return None
  }
  let mut v_node_opt : @xml.XmlNode? = None
  for cid in cnode.children {
    let child = doc.node(cid).unwrap()
    if child.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    if child.local_name == "f" || child.local_name == "is" {
      return None
    }
    if child.local_name == "v" {
      if v_node_opt is Some(_) || !child.children.is_empty() {
        return None
      }
      v_node_opt = Some(child)
    }
  }
  match v_node_opt {
    Some(v_node) => Some(doc.replace_element_text_patch(v_node.id, raw_v_text))
    None => None
  }
}

///|
fn format_cell_xml(
  prefix : String,
  record : @store.CellRecord,
  planned_sst_index : Map[String, Int32],
  xmlns_attr~ : String = "",
  extra_attrs~ : String = "",
  preserved_children~ : String = "",
) -> String raise @base.CoreError {
  let r = record.coord.to_a1()
  let s_attr = match record.style_index {
    Some(s) => " s=\"\{s}\""
    None => ""
  }
  match record.value {
    Empty =>
      if preserved_children.is_empty() {
        "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr}\{extra_attrs}/>"
      } else {
        "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr}\{extra_attrs}>\{preserved_children}</\{prefix}c>"
      }
    Number(n) => {
      guard !n.is_nan() && !n.is_inf() else {
        raise @base.InvalidTarget(
          reason="cannot serialize non-finite cell number",
        )
      }
      let num_str = if n == 0.0 { "0" } else { n.to_string() }
      "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr}\{extra_attrs}><\{prefix}v>\{num_str}</\{prefix}v>\{preserved_children}</\{prefix}c>"
    }
    Bool(b) => {
      let bv = if b { "1" } else { "0" }
      "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr} t=\"b\"\{extra_attrs}><\{prefix}v>\{bv}</\{prefix}v>\{preserved_children}</\{prefix}c>"
    }
    Text(s) =>
      match resolved_sst_index(record, planned_sst_index) {
        Some(idx) =>
          "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr} t=\"s\"\{extra_attrs}><\{prefix}v>\{idx}</\{prefix}v>\{preserved_children}</\{prefix}c>"
        None => {
          let encoded = escape_xstring(s)
          let space = if needs_xml_space_preserve(encoded) {
            " xml:space=\"preserve\""
          } else {
            ""
          }
          let escaped = @xml.escape_xml_text(encoded)
          "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr} t=\"inlineStr\"\{extra_attrs}><\{prefix}is><\{prefix}t\{space}>\{escaped}</\{prefix}t></\{prefix}is>\{preserved_children}</\{prefix}c>"
        }
      }
    Error(e) => {
      let escaped = @xml.escape_xml_text(e)
      "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr} t=\"e\"\{extra_attrs}><\{prefix}v>\{escaped}</\{prefix}v>\{preserved_children}</\{prefix}c>"
    }
  }
}

///|
fn strip_leading_eq_formula(expr : String) -> String {
  let trimmed = expr.trim().to_owned()
  if trimmed.has_prefix("=") {
    trimmed[1:].to_owned()
  } else {
    trimmed
  }
}

///|
fn format_cell_xml_with_formula(
  prefix : String,
  record : @store.CellRecord,
  formula_state : FormulaSaveState,
  raw_f_xml_opt : String?,
  xmlns_attr~ : String = "",
  extra_attrs~ : String = "",
  preserved_children~ : String = "",
) -> String raise @base.CoreError {
  let r = record.coord.to_a1()
  let s_attr = match record.style_index {
    Some(s) => " s=\"\{s}\""
    None => ""
  }
  let (expr_override, array_ref_opt) = match formula_state {
    Cached(formula_expr~, array_ref~, ..) => (formula_expr, array_ref)
    OmitCache(formula_expr~, array_ref~) => (formula_expr, array_ref)
  }
  let raw_has_array = match raw_f_xml_opt {
    Some(raw) => raw.contains("t=\"array\"") || raw.contains("t='array'")
    None => false
  }
  let raw_matches_array_ref = match (raw_f_xml_opt, array_ref_opt) {
    (Some(raw), Some(ref_str)) =>
      (raw.contains("t=\"array\"") || raw.contains("t='array'")) &&
      (raw.contains("ref=\"\{ref_str}\"") || raw.contains("ref='\{ref_str}'"))
    _ => false
  }
  let body_expr : () -> String raise @base.CoreError = () => {
    match expr_override {
      Some(new_expr) => @xml.escape_xml_text(strip_leading_eq_formula(new_expr))
      None =>
        match record.formula {
          Some(fc) => @xml.escape_xml_text(strip_leading_eq_formula(fc.expr))
          None =>
            raise @base.InvalidTarget(
              reason="missing formula expression for formula cell \{r}",
            )
        }
    }
  }
  let f_xml = match array_ref_opt {
    Some(ref_str) =>
      if expr_override is None && raw_matches_array_ref {
        raw_f_xml_opt.unwrap()
      } else {
        let escaped_ref = @xml.escape_xml_attr(ref_str)
        "<\{prefix}f t=\"array\" ref=\"\{escaped_ref}\">\{body_expr()}</\{prefix}f>"
      }
    None =>
      if expr_override is Some(_) || raw_has_array {
        "<\{prefix}f>\{body_expr()}</\{prefix}f>"
      } else {
        match raw_f_xml_opt {
          Some(raw) => raw
          None => "<\{prefix}f>\{body_expr()}</\{prefix}f>"
        }
      }
  }
  let (t_attr, v_xml) = match formula_state {
    OmitCache(..) => ("", "")
    Cached(value~, ..) =>
      match value {
        Empty => ("", "")
        Number(n) => {
          guard !n.is_nan() && !n.is_inf() else {
            raise @base.InvalidTarget(
              reason="cannot serialize non-finite formula cell number",
            )
          }
          let num_str = if n == 0.0 { "0" } else { n.to_string() }
          ("", "<\{prefix}v>\{num_str}</\{prefix}v>")
        }
        Bool(b) => {
          let bv = if b { "1" } else { "0" }
          (" t=\"b\"", "<\{prefix}v>\{bv}</\{prefix}v>")
        }
        Text(s) => {
          let encoded = escape_xstring(s)
          let space = if needs_xml_space_preserve(encoded) {
            " xml:space=\"preserve\""
          } else {
            ""
          }
          let escaped = @xml.escape_xml_text(encoded)
          (" t=\"str\"", "<\{prefix}v\{space}>\{escaped}</\{prefix}v>")
        }
        Error(e) => {
          let escaped = @xml.escape_xml_text(e)
          (" t=\"e\"", "<\{prefix}v>\{escaped}</\{prefix}v>")
        }
      }
  }
  "<\{prefix}c\{xmlns_attr} r=\"\{r}\"\{s_attr}\{t_attr}\{extra_attrs}>\{f_xml}\{v_xml}\{preserved_children}</\{prefix}c>"
}

///|
fn format_cell_xml_dispatch(
  prefix : String,
  record : @store.CellRecord,
  planned_sst_index : Map[String, Int32],
  formula_states : Map[@store.CellCoord, FormulaSaveState]?,
  raw_f_xml_opt : String?,
  xmlns_attr~ : String = "",
  extra_attrs~ : String = "",
  preserved_children~ : String = "",
) -> String raise @base.CoreError {
  match formula_states {
    Some(fmap) =>
      match fmap.get(record.coord) {
        Some(fstate) =>
          return format_cell_xml_with_formula(
            prefix,
            record,
            fstate,
            raw_f_xml_opt,
            xmlns_attr~,
            extra_attrs~,
            preserved_children~,
          )
        None => ()
      }
    None => ()
  }
  format_cell_xml(
    prefix,
    record,
    planned_sst_index,
    xmlns_attr~,
    extra_attrs~,
    preserved_children~,
  )
}

///|
fn has_formula_save_state(
  formula_states : Map[@store.CellCoord, FormulaSaveState]?,
  coord : @store.CellCoord,
) -> Bool {
  match formula_states {
    Some(fmap) => fmap.contains(coord)
    None => false
  }
}

///|
fn find_raw_f_xml(
  doc : @xml.XmlDocument,
  cnode : @xml.XmlNode,
  supported : Array[String],
) -> String? raise @base.CoreError {
  match find_effective_child(doc, cnode.id, "f", supported) {
    Some(fid) => Some(doc.raw_slice(fid).to_owned())
    None => None
  }
}

///|
fn is_removed_empty_cell(record : @store.CellRecord) -> Bool {
  record.value is Empty && record.style_index is None
}

///|
fn node_contains_extlst(doc : @xml.XmlDocument, node_id : Int32) -> Bool {
  let node = doc.node(node_id).unwrap()
  if node.local_name == "extLst" &&
    node.canonical_namespace_uri() == SPREADSHEETML_NS {
    return true
  }
  if node.namespace_uri == @xml.MCE_NAMESPACE_URI &&
    node.local_name == "AlternateContent" {
    for cid in node.children {
      let branch = doc.node(cid).unwrap()
      if branch.namespace_uri == @xml.MCE_NAMESPACE_URI &&
        (branch.local_name == "Choice" || branch.local_name == "Fallback") {
        for bcid in branch.children {
          if node_contains_extlst(doc, bcid) {
            return true
          }
        }
      }
    }
  }
  false
}

///|
fn find_extlst_insert_offset(
  doc : @xml.XmlDocument,
  parent : @xml.XmlNode,
) -> Int32 {
  for cid in parent.children {
    if node_contains_extlst(doc, cid) {
      return doc.node(cid).unwrap().raw_start
    }
  }
  parent.closing_start
}

///|
fn add_insert_fragment(
  inserts : Map[Int32, StringBuilder],
  offset : Int32,
  fragment : String,
) -> Unit {
  match inserts.get(offset) {
    Some(sb) => sb.write_string(fragment)
    None => {
      let sb = StringBuilder()
      sb.write_string(fragment)
      inserts[offset] = sb
    }
  }
}

///|
fn maybe_dimension_patch(
  doc : @xml.XmlDocument,
  root_id : Int32,
  supported : Array[String],
  dirty_non_empty : Array[@store.CellCoord],
) -> @xml.XmlPatch? raise @base.CoreError {
  if dirty_non_empty.is_empty() {
    return None
  }
  guard find_effective_child(doc, root_id, "dimension", supported)
    is Some(dim_id) else {
    return None
  }
  let dim_node = doc.node(dim_id).unwrap()
  guard dim_node.find_attribute("ref") is Some(ref_attr) else { return None }
  let (init_min_r, init_max_r, init_min_c, init_max_c) = match
    ref_attr.value.find(":") {
    Some(colon) => {
      let a = @store.CellCoord::parse_a1(ref_attr.value[:colon].to_owned())
      let b = @store.CellCoord::parse_a1(ref_attr.value[colon + 1:].to_owned())
      (a.row.min(b.row), a.row.max(b.row), a.col.min(b.col), a.col.max(b.col))
    }
    None => {
      let a = @store.CellCoord::parse_a1(ref_attr.value)
      (a.row, a.row, a.col, a.col)
    }
  }
  let mut min_r = init_min_r
  let mut max_r = init_max_r
  let mut min_c = init_min_c
  let mut max_c = init_max_c
  let mut expanded = false
  for coord in dirty_non_empty {
    if coord.row < min_r {
      min_r = coord.row
      expanded = true
    }
    if coord.row > max_r {
      max_r = coord.row
      expanded = true
    }
    if coord.col < min_c {
      min_c = coord.col
      expanded = true
    }
    if coord.col > max_c {
      max_c = coord.col
      expanded = true
    }
  }
  if !expanded {
    return None
  }
  let start = @store.CellCoord::new(row=min_r, col=min_c).to_a1()
  let end = @store.CellCoord::new(row=max_r, col=max_c).to_a1()
  let replacement = if min_r == max_r && min_c == max_c {
    start
  } else {
    "\{start}:\{end}"
  }
  Some(
    @xml.XmlPatch::new(
      start=ref_attr.value_start,
      end=ref_attr.value_end,
      replacement~,
    ),
  )
}

///|
fn explicit_r_attr_patch(
  node : @xml.XmlNode,
  r_value : String,
) -> @xml.XmlPatch {
  let offset = node.raw_start + 1 + node.qualified_name.length()
  @xml.XmlPatch::new(start=offset, end=offset, replacement=" r=\"\{r_value}\"")
}

///|
/// Surgically patch only dirty cells in `sheet` against its cached `XmlDocument`.
fn serialize_worksheet_surgical(
  doc : @xml.XmlDocument,
  sheet : @store.SheetState,
  live_dirty : Array[@store.CellRecord],
  planned_sst_index : Map[String, Int32],
  formula_states~ : Map[@store.CellCoord, FormulaSaveState]? = None,
  base_merge_ranges~ : ReadOnlyArray[@store.MergeRange] = sheet.merge_ranges(),
) -> Bytes raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let dirty_by_row : Map[Int32, Array[@store.CellRecord]] = Map([])
  let dirty_non_empty : Array[@store.CellCoord] = []
  let dirty_row_nums : Array[Int32] = []
  for rec in live_dirty {
    if has_formula_save_state(formula_states, rec.coord) ||
      !is_removed_empty_cell(rec) {
      dirty_non_empty.push(rec.coord)
    }
    match dirty_by_row.get(rec.coord.row) {
      Some(arr) => arr.push(rec)
      None => {
        dirty_by_row[rec.coord.row] = [rec]
        dirty_row_nums.push(rec.coord.row)
      }
    }
  }
  let patches : Array[@xml.XmlPatch] = []
  if utf8_decl_patch(doc) is Some(p) {
    patches.push(p)
  }
  let root = doc.root()
  if sheet.has_structural_change() {
    if find_effective_child(doc, root.id, "dimension", supported)
      is Some(dim_id) {
      let dim_node = doc.node(dim_id).unwrap()
      patches.push(
        @xml.XmlPatch::new(
          start=dim_node.raw_start,
          end=dim_node.raw_end,
          replacement="",
        ),
      )
    }
  } else if maybe_dimension_patch(doc, root.id, supported, dirty_non_empty)
    is Some(p) {
    patches.push(p)
  }
  if maybe_merge_cells_patch(
      doc,
      root,
      supported,
      sheet.merge_ranges(),
      base_merge_ranges,
    )
    is Some(p) {
    patches.push(p)
  }
  guard find_effective_child(doc, root.id, "sheetData", supported)
    is Some(sd_id) else {
    raise @base.InvalidTarget(
      reason="missing <sheetData> in worksheet \{sheet.part_path}",
    )
  }
  let sd_node = doc.node(sd_id).unwrap()
  let (row_prefix, row_xmlns) = doc.resolve_tag_context(
    sd_id,
    SPREADSHEETML_NS,
    preferred_ns_uri=root.namespace_uri,
  )
  if sd_node.empty {
    let rows_buf = StringBuilder()
    for r in dirty_row_nums {
      let row_cells = dirty_by_row[r]
      let cells_buf = StringBuilder()
      for rec in row_cells {
        if has_formula_save_state(formula_states, rec.coord) ||
          !is_removed_empty_cell(rec) {
          cells_buf.write_string(
            format_cell_xml_dispatch(
              row_prefix,
              rec,
              planned_sst_index,
              formula_states,
              None,
            ),
          )
        }
      }
      let inner = cells_buf.to_string()
      if !inner.is_empty() {
        rows_buf.write_string(
          "<\{row_prefix}row\{row_xmlns} r=\"\{r}\">\{inner}</\{row_prefix}row>",
        )
      }
    }
    let all_rows = rows_buf.to_string()
    if !all_rows.is_empty() {
      doc.verify_fragment_semantic(
        sd_id,
        all_rows,
        expected_canonical_ns=SPREADSHEETML_NS,
      )
      patches.push(
        @xml.XmlPatch::new(
          start=sd_node.raw_end - 2,
          end=sd_node.raw_end,
          replacement=">" + all_rows + "</" + sd_node.qualified_name + ">",
        ),
      )
    }
  } else {
    let existing_rows : Array[(Int32, @xml.XmlNode)] = []
    let existing_row_map : Map[Int32, @xml.XmlNode] = Map([])
    let mut seq_row = 1
    for rid in @xml.effective_children(doc, sd_id, supported) {
      let rnode = doc.node(rid).unwrap()
      if rnode.local_name != "row" ||
        rnode.canonical_namespace_uri() != SPREADSHEETML_NS {
        continue
      }
      let rnum = match rnode.attribute("r") {
        Some(raw) => parse_non_negative_int(raw, "row.r")
        None => seq_row
      }
      seq_row = rnum + 1
      existing_rows.push((rnum, rnode))
      existing_row_map[rnum] = rnode
    }
    let default_row_anchor = find_extlst_insert_offset(doc, sd_node)
    let inserts : Map[Int32, StringBuilder] = Map([])
    let patched_row_r_indices : Map[Int32, Bool] = Map([])
    for rnum in dirty_row_nums {
      let row_cells = dirty_by_row[rnum]
      match existing_row_map.get(rnum) {
        Some(rnode) => {
          let (cell_prefix, cell_xmlns) = doc.resolve_tag_context(
            rnode.id,
            SPREADSHEETML_NS,
            preferred_ns_uri=root.namespace_uri,
          )
          if rnode.empty {
            let cells_buf = StringBuilder()
            for rec in row_cells {
              if has_formula_save_state(formula_states, rec.coord) ||
                !is_removed_empty_cell(rec) {
                cells_buf.write_string(
                  format_cell_xml_dispatch(
                    cell_prefix,
                    rec,
                    planned_sst_index,
                    formula_states,
                    None,
                    xmlns_attr=cell_xmlns,
                  ),
                )
              }
            }
            let inner = cells_buf.to_string()
            if !inner.is_empty() {
              doc.verify_fragment_semantic(
                rnode.id,
                inner,
                expected_canonical_ns=SPREADSHEETML_NS,
              )
              patches.push(
                @xml.XmlPatch::new(
                  start=rnode.raw_end - 2,
                  end=rnode.raw_end,
                  replacement=">" + inner + "</" + rnode.qualified_name + ">",
                ),
              )
            }
          } else {
            let existing_cols : Array[(Int32, @xml.XmlNode)] = []
            let existing_col_map : Map[Int32, @xml.XmlNode] = Map([])
            let col_pos_map : Map[Int32, Int32] = Map([])
            let mut seq_col = 1
            for cid in @xml.effective_children(doc, rnode.id, supported) {
              let cnode = doc.node(cid).unwrap()
              if cnode.local_name != "c" ||
                cnode.canonical_namespace_uri() != SPREADSHEETML_NS {
                continue
              }
              let cnum = match cnode.attribute("r") {
                Some(a1) => @store.CellCoord::parse_a1(a1).col
                None => seq_col
              }
              seq_col = cnum + 1
              col_pos_map[cnum] = existing_cols.length()
              existing_cols.push((cnum, cnode))
              existing_col_map[cnum] = cnode
            }
            let default_col_anchor = find_extlst_insert_offset(doc, rnode)
            let deleted_col_indices : Array[Int32] = []
            let removed_col_indices : Map[Int32, Bool] = Map([])
            let rewritten_col_indices : Map[Int32, Bool] = Map([])
            let inserted_before_col_indices : Array[Int32] = []
            for rec in row_cells {
              let is_formula = has_formula_save_state(formula_states, rec.coord)
              match existing_col_map.get(rec.coord.col) {
                Some(cnode) => {
                  let has_struct = sheet.has_structural_change()
                  let fast_patch = if is_formula || has_struct {
                    None
                  } else {
                    try_fast_value_patch(doc, cnode, rec, planned_sst_index)
                  }
                  match fast_patch {
                    Some(v_patch) => patches.push(v_patch)
                    None => {
                      let extra_attrs = if has_struct {
                        ""
                      } else {
                        collect_extra_cell_attrs(cnode)
                      }
                      let preserved_children = if has_struct {
                        ""
                      } else {
                        collect_preserved_cell_children(doc, cnode)
                      }
                      let raw_f_xml_opt = if is_formula {
                        find_raw_f_xml(doc, cnode, supported)
                      } else {
                        None
                      }
                      let c_prefix = element_prefix(cnode)
                      let repl = if !is_formula &&
                        is_removed_empty_cell(rec) &&
                        extra_attrs.is_empty() &&
                        preserved_children.is_empty() {
                        if col_pos_map.get(rec.coord.col) is Some(pos) {
                          deleted_col_indices.push(pos)
                          removed_col_indices[pos] = true
                        }
                        ""
                      } else {
                        if col_pos_map.get(rec.coord.col) is Some(pos) {
                          rewritten_col_indices[pos] = true
                        }
                        format_cell_xml_dispatch(
                          c_prefix,
                          rec,
                          planned_sst_index,
                          formula_states,
                          raw_f_xml_opt,
                          extra_attrs~,
                          preserved_children~,
                        )
                      }
                      if !repl.is_empty() {
                        doc.verify_fragment_semantic(
                          rnode.id,
                          repl,
                          expected_canonical_ns=SPREADSHEETML_NS,
                        )
                      }
                      patches.push(
                        @xml.XmlPatch::new(
                          start=cnode.raw_start,
                          end=cnode.raw_end,
                          replacement=repl,
                        ),
                      )
                    }
                  }
                }
                None =>
                  if is_formula || !is_removed_empty_cell(rec) {
                    let mut anchor = default_col_anchor
                    for j in 0..<existing_cols.length() {
                      let pair = existing_cols[j]
                      if pair.0 > rec.coord.col {
                        anchor = pair.1.raw_start
                        inserted_before_col_indices.push(j)
                        break
                      }
                    }
                    let cell_xml = format_cell_xml_dispatch(
                      cell_prefix,
                      rec,
                      planned_sst_index,
                      formula_states,
                      None,
                      xmlns_attr=cell_xmlns,
                    )
                    doc.verify_fragment_semantic(
                      rnode.id,
                      cell_xml,
                      expected_canonical_ns=SPREADSHEETML_NS,
                    )
                    add_insert_fragment(inserts, anchor, cell_xml)
                  }
              }
            }
            // Pin implicit `r` on the first surviving `<c>` after any removed `<c>`
            // or immediately after any inserted `<c>` so omitted coordinates never shift.
            let patched_col_r_indices : Map[Int32, Bool] = Map([])
            deleted_col_indices.sort()
            let mut next_check_start = 0
            for idx in deleted_col_indices {
              if idx < next_check_start {
                continue
              }
              let mut j = idx + 1
              while j < existing_cols.length() &&
                    removed_col_indices.contains(j) {
                j += 1
              }
              next_check_start = j
              if j < existing_cols.length() &&
                !rewritten_col_indices.contains(j) &&
                !patched_col_r_indices.contains(j) {
                let (next_cnum, next_cnode) = existing_cols[j]
                if next_cnode.attribute("r") is None {
                  let a1 = @store.CellCoord::new(row=rnum, col=next_cnum).to_a1()
                  patches.push(explicit_r_attr_patch(next_cnode, a1))
                  patched_col_r_indices[j] = true
                }
              }
            }
            for j in inserted_before_col_indices {
              if !removed_col_indices.contains(j) &&
                !rewritten_col_indices.contains(j) &&
                !patched_col_r_indices.contains(j) {
                let (next_cnum, next_cnode) = existing_cols[j]
                if next_cnode.attribute("r") is None {
                  let a1 = @store.CellCoord::new(row=rnum, col=next_cnum).to_a1()
                  patches.push(explicit_r_attr_patch(next_cnode, a1))
                  patched_col_r_indices[j] = true
                }
              }
            }
          }
        }
        None => {
          let cells_buf = StringBuilder()
          for rec in row_cells {
            if has_formula_save_state(formula_states, rec.coord) ||
              !is_removed_empty_cell(rec) {
              cells_buf.write_string(
                format_cell_xml_dispatch(
                  row_prefix,
                  rec,
                  planned_sst_index,
                  formula_states,
                  None,
                ),
              )
            }
          }
          let inner = cells_buf.to_string()
          if !inner.is_empty() {
            let mut anchor = default_row_anchor
            for j in 0..<existing_rows.length() {
              let pair = existing_rows[j]
              if pair.0 > rnum {
                anchor = pair.1.raw_start
                if pair.1.attribute("r") is None &&
                  !patched_row_r_indices.contains(j) {
                  patches.push(
                    explicit_r_attr_patch(pair.1, pair.0.to_string()),
                  )
                  patched_row_r_indices[j] = true
                }
                break
              }
            }
            let row_xml = "<\{row_prefix}row\{row_xmlns} r=\"\{rnum}\">\{inner}</\{row_prefix}row>"
            doc.verify_fragment_semantic(
              sd_id,
              row_xml,
              expected_canonical_ns=SPREADSHEETML_NS,
            )
            add_insert_fragment(inserts, anchor, row_xml)
          }
        }
      }
    }
    for offset, sb in inserts {
      patches.push(
        @xml.XmlPatch::new(start=offset, end=offset, replacement=sb.to_string()),
      )
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  @utf8.encode(patched)
}

///|
/// Surgically append save-time planned `<si>` entries to `xl/sharedStrings.xml`,
/// keeping every original `<si>...</si>` slice completely verbatim.
fn serialize_shared_strings_surgical(
  doc : @xml.XmlDocument,
  base_sst_len : Int32,
  planned_new_strings : Array[String],
  base_ref_count : Int32?,
  sst_ref_delta : Int32,
) -> Bytes raise @base.CoreError {
  let root = doc.root()
  let (si_prefix, si_xmlns) = doc.resolve_tag_context(
    root.id,
    SPREADSHEETML_NS,
    preferred_ns_uri=root.namespace_uri,
  )
  let patches : Array[@xml.XmlPatch] = []
  if utf8_decl_patch(doc) is Some(p) {
    patches.push(p)
  }
  if !planned_new_strings.is_empty() &&
    root.find_attribute("uniqueCount") is Some(uc_attr) {
    patches.push(
      @xml.XmlPatch::new(
        start=uc_attr.value_start,
        end=uc_attr.value_end,
        replacement=(base_sst_len + planned_new_strings.length()).to_string(),
      ),
    )
  }
  if (!planned_new_strings.is_empty() || sst_ref_delta != 0) &&
    base_ref_count is Some(base_cnt) &&
    root.find_attribute("count") is Some(cnt_attr) {
    let next_cnt = (base_cnt + sst_ref_delta).max(0)
    patches.push(
      @xml.XmlPatch::new(
        start=cnt_attr.value_start,
        end=cnt_attr.value_end,
        replacement=next_cnt.to_string(),
      ),
    )
  }
  let appended = StringBuilder()
  for text in planned_new_strings {
    let encoded = escape_xstring(text)
    let space = if needs_xml_space_preserve(encoded) {
      " xml:space=\"preserve\""
    } else {
      ""
    }
    let escaped = @xml.escape_xml_text(encoded)
    appended.write_string(
      "<\{si_prefix}si\{si_xmlns}><\{si_prefix}t\{space}>\{escaped}</\{si_prefix}t></\{si_prefix}si>",
    )
  }
  let append_xml = appended.to_string()
  if !append_xml.is_empty() {
    doc.verify_fragment_semantic(
      root.id,
      append_xml,
      expected_canonical_ns=SPREADSHEETML_NS,
    )
    if root.empty {
      patches.push(
        @xml.XmlPatch::new(
          start=root.raw_end - 2,
          end=root.raw_end,
          replacement=">" + append_xml + "</" + root.qualified_name + ">",
        ),
      )
    } else {
      let insert_offset = find_extlst_insert_offset(doc, root)
      patches.push(
        @xml.XmlPatch::new(
          start=insert_offset,
          end=insert_offset,
          replacement=append_xml,
        ),
      )
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  @utf8.encode(patched)
}
