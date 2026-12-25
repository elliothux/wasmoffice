///|
priv struct TmplIterFrame {
  body_start : Int32
  body_end : Int32
  out_start : Int32
  mut out_end : Int32
}

///|
priv struct TmplEmittedCell {
  col : Int32
  src_cell : Cell
  style : Int32
  is_formula : Bool
  formula : String
  modified : Bool
  value : Value
  needs_date_style : Bool
}

///|
priv struct TmplEmittedRow {
  out_row : Int32
  row_node_id : Int32?
  cells : Array[TmplEmittedCell]
  frames : Array[TmplIterFrame]
}

///|
priv struct TmplRowRange {
  src_start : Int32
  src_end : Int32
  out_start : Int32
}

///|
priv struct TmplSheetRowMap {
  has_loops : Bool
  max_src_row : Int32
  total_delta : Int32
  mapped_rows : Map[Int32, Array[Int32]]
  blank_ranges : Array[TmplRowRange]
  loop_rows : Set[Int32]
}

///|
fn tmpl_update_bounds(
  bounds : (Int32, Int32)?,
  lo : Int32,
  hi : Int32,
) -> (Int32, Int32)? {
  if lo > hi {
    return bounds
  }
  match bounds {
    None => Some((lo, hi))
    Some((mn, mx)) => Some((mn.min(lo), mx.max(hi)))
  }
}

///|
fn tmpl_bounds_from(
  mapped_rows : Map[Int32, Array[Int32]],
  blank_ranges : Array[TmplRowRange],
  max_src_row : Int32,
  total_delta : Int32,
  lo : Int32,
  hi : Int32,
  frame : TmplIterFrame?,
) -> (Int32, Int32)? {
  if lo > hi {
    return None
  }
  let mut bounds : (Int32, Int32)? = None
  let capped = hi.min(max_src_row)
  if lo <= capped {
    for src_row, list in mapped_rows {
      if src_row >= lo && src_row <= capped {
        for m in list {
          if frame is None ||
            (m >= frame.unwrap().out_start && m <= frame.unwrap().out_end) {
            bounds = tmpl_update_bounds(bounds, m, m)
          }
        }
      }
    }
    for br in blank_ranges {
      let ilo = lo.max(br.src_start)
      let ihi = capped.min(br.src_end)
      if ilo <= ihi {
        let olo = br.out_start + (ilo - br.src_start)
        let ohi = br.out_start + (ihi - br.src_start)
        let (flo, fhi) = match frame {
          None => (olo, ohi)
          Some(f) => (olo.max(f.out_start), ohi.min(f.out_end))
        }
        bounds = tmpl_update_bounds(bounds, flo, fhi)
      }
    }
  }
  if hi > max_src_row && frame is None {
    let ilo = lo.max(max_src_row + 1)
    if ilo <= hi {
      let olo = (ilo + total_delta).max(1)
      let ohi = (hi + total_delta).min(WorksheetRows)
      bounds = tmpl_update_bounds(bounds, olo, ohi)
    }
  }
  bounds
}

///|
fn TmplSheetRowMap::touches_loop(
  self : TmplSheetRowMap,
  lo : Int32,
  hi : Int32,
) -> Bool {
  self.loop_rows.iter().any(r => r >= lo && r <= hi)
}

///|
fn TmplSheetRowMap::emitted_bounds(
  self : TmplSheetRowMap,
  lo : Int32,
  hi : Int32,
  frame : TmplIterFrame?,
) -> (Int32, Int32)? {
  tmpl_bounds_from(
    self.mapped_rows,
    self.blank_ranges,
    self.max_src_row,
    self.total_delta,
    lo,
    hi,
    frame,
  )
}

///|
fn TmplSheetRowMap::first_emitted(
  self : TmplSheetRowMap,
  src_row : Int32,
  frame : TmplIterFrame?,
) -> Int32? {
  self.emitted_bounds(src_row, src_row, frame).map(b => b.0)
}

///|
fn TmplSheetRowMap::map_static_row(
  self : TmplSheetRowMap,
  src_row : Int32,
) -> Int32? {
  if self.first_emitted(src_row, None) is Some(direct) {
    return Some(direct)
  }
  if src_row > self.max_src_row {
    let s = src_row + self.total_delta
    return if s >= 1 && s <= WorksheetRows { Some(s) } else { None }
  }
  let mut best : Int32? = None
  for r, list in self.mapped_rows {
    if r < src_row && !list.is_empty() {
      let last = list[list.length() - 1]
      if best is None || last > best.unwrap() {
        best = Some(last)
      }
    }
  }
  for br in self.blank_ranges {
    if br.src_start < src_row {
      let hi = br.src_end.min(src_row - 1)
      let last = br.out_start + (hi - br.src_start)
      if best is None || last > best.unwrap() {
        best = Some(last)
      }
    }
  }
  best.map(v => v + 1)
}

///|
fn tmpl_find_enclosing_frame(
  frames : Array[TmplIterFrame],
  lo : Int32,
  hi : Int32,
) -> TmplIterFrame? {
  for i = frames.length() - 1; i >= 0; i = i - 1 {
    if lo >= frames[i].body_start && hi <= frames[i].body_end {
      return Some(frames[i])
    }
  }
  None
}

///|
fn tmpl_rewrite_formula(
  formula : String,
  owner_lower : String,
  owner_frames : Array[TmplIterFrame],
  row_maps : Map[String, TmplSheetRowMap],
) -> String raise @failure.Failure {
  let spans : Array[(Int32, Int32)] = []
  let tokens = formula_tokens(formula, spans~)
  let output = StringBuilder()
  let call_stack : Array[String] = []
  let mut cursor = 0
  let mut i = 0
  while i < tokens.length() - 1 {
    if tokens[i] is Word(fn_name) && tokens.get(i + 1) is Some(Operator("(")) {
      call_stack.push(fn_name.to_upper())
      i += 2
      continue
    }
    if tokens[i] is Operator("(") {
      call_stack.push("")
      i += 1
      continue
    }
    if tokens[i] is Operator(")") {
      ignore(call_stack.pop())
      i += 1
      continue
    }
    if tokens[i] is Brackets(_) && tokens.get(i + 2) is Some(Operator("!")) {
      i = deleted_reference_end(tokens, i + 2) + 1
      continue
    }
    let prefix_idx = i
    let mut target_lower = owner_lower
    if tokens.get(i + 1) is Some(Operator("!")) {
      if span_tokens(tokens, i + 1) is Some(_) {
        i = deleted_reference_end(tokens, i + 1) + 1
        continue
      }
      match tokens[i] {
        Word(n) | Quoted(n, true) => target_lower = n.to_lower()
        _ => {
          i += 2
          continue
        }
      }
      i += 2
    }
    if i >= tokens.length() - 1 {
      break
    }
    let first_idx = i
    let first = if tokens[i] is Word(_) {
      axis_reference(formula[spans[i].0:spans[i].1].to_owned())
    } else {
      None
    }
    let last_idx = if tokens.get(i + 1) is Some(Operator(":")) &&
      i + 2 < tokens.length() - 1 {
      i + 2
    } else {
      i
    }
    i = last_idx + 1
    guard first is Some(first_ref) else { continue }
    if (first_idx == last_idx && !(first_ref is Cell(_))) ||
      tokens.get(last_idx + 1) is Some(Operator("(")) {
      continue
    }
    let last_ref = if first_idx == last_idx {
      first_ref
    } else if tokens[last_idx] is Word(_) {
      match
        axis_reference(formula[spans[last_idx].0:spans[last_idx].1].to_owned()) {
        Some(r) => r
        None => continue
      }
    } else {
      continue
    }
    guard row_maps.get(target_lower) is Some(row_map) && row_map.has_loops else {
      continue
    }
    let own = target_lower == owner_lower
    if (first_ref, last_ref) is (Cell(fa), Cell(fb)) {
      if first_idx == last_idx {
        if fa.fixed_row {
          continue
        }
        let frame = if own {
          tmpl_find_enclosing_frame(
            owner_frames,
            fa.address.row,
            fa.address.row,
          )
        } else {
          None
        }
        let (sp, repl) = match row_map.first_emitted(fa.address.row, frame) {
          None => (spans[prefix_idx].0, "#REF!")
          Some(only) =>
            (
              spans[first_idx].0,
              FormulaAddress::{ ..fa, address: { ..fa.address, row: only, }, }.source(),
            )
        }
        output.write_view(formula[cursor:sp])
        output.write_string(repl)
        cursor = spans[last_idx].1
      } else {
        if fa.fixed_row && fb.fixed_row {
          continue
        }
        let (lo, hi) = (
          fa.address.row.min(fb.address.row),
          fa.address.row.max(fb.address.row),
        )
        let frame = if own {
          tmpl_find_enclosing_frame(owner_frames, lo, hi)
        } else {
          None
        }
        let (new_top, new_bot, collapsed) = if frame is Some(_) ||
          row_map.touches_loop(lo, hi) {
          match row_map.emitted_bounds(lo, hi, frame) {
            None => (0, 0, true)
            Some((mn, mx)) => (mn, mx, false)
          }
        } else {
          let t = if fa.fixed_row {
            lo
          } else {
            row_map.map_static_row(lo).unwrap_or(lo)
          }
          let b = if fb.fixed_row {
            hi
          } else {
            row_map.map_static_row(hi).unwrap_or(hi)
          }
          (t.min(b), t.max(b), false)
        }
        if collapsed {
          output.write_view(formula[cursor:spans[prefix_idx].0])
          output.write_string(
            if call_stack.last() == Some("SUM") {
              "0"
            } else {
              "#REF!"
            },
          )
          cursor = spans[last_idx].1
        } else {
          let na_r = if fa.fixed_row {
            fa.address.row
          } else if fa.address.row <= fb.address.row {
            new_top
          } else {
            new_bot
          }
          let nb_r = if fb.fixed_row {
            fb.address.row
          } else if fa.address.row <= fb.address.row {
            new_bot
          } else {
            new_top
          }
          if na_r != fa.address.row || nb_r != fb.address.row {
            let na : FormulaAddress = {
              ..fa,
              address: { ..fa.address, row: na_r, },
            }
            let nb : FormulaAddress = {
              ..fb,
              address: { ..fb.address, row: nb_r, },
            }
            output.write_view(formula[cursor:spans[first_idx].0])
            output.write_string(na.source() + ":" + nb.source())
            cursor = spans[last_idx].1
          }
        }
      }
    }
  }
  output.write_view(formula[cursor:])
  let result = output.to_string()
  guard result.length() <= FormulaSourceUnits else {
    @failure.reject(
      "limit-exceeded", "Expanded template formula exceeds source budget",
    )
  }
  result
}

///|
fn tmpl_cloned_cell_xml(
  tree : Tree,
  source : String,
  prefix : String,
  out_addr : Address,
  ec : TmplEmittedCell,
  rewritten_formula : String?,
) -> String raise @failure.Failure {
  let node = tree.nodes[ec.src_cell.node]
  let skip = if ec.is_formula || ec.modified {
    ["r", "s", "t", "cm"]
  } else {
    ["r", "s"]
  }
  let out = StringBuilder()
  out.write_string(
    "<\{node.qualified} r=\"\{out_addr.name()}\" s=\"\{ec.style}\"",
  )
  out.write_string(tmpl_copy_attrs(source, node, skip))
  for (ns_prefix, uri) in node.namespaces {
    let name = if ns_prefix.is_empty() { "xmlns" } else { "xmlns:" + ns_prefix }
    out.write_string(" \{name}=\"\{escaped_attribute(uri)}\"")
  }
  if ec.is_formula {
    out.write_string(
      "><\{prefix}f>\{@xml.escape_text(rewritten_formula.unwrap_or(ec.formula))}</\{prefix}f></\{node.qualified}>",
    )
  } else if ec.modified {
    let (kind_attr, body) = value_xml(prefix, ec.value)
    out.write_string(kind_attr)
    out.write_string(
      if body.is_empty() {
        "/>"
      } else {
        ">\{body}</\{node.qualified}>"
      },
    )
  } else if node.empty {
    out.write_string("/>")
  } else {
    out.write_string(">")
    out.write_view(source[node.opening_end:node.closing_start])
    out.write_string("</\{node.qualified}>")
  }
  out.to_string()
}

///|
fn tmpl_remap_range(row_map : TmplSheetRowMap, range : Range) -> Range? {
  match row_map.emitted_bounds(range.top, range.bottom, None) {
    None => None
    Some((mn, mx)) => Some({ ..range, top: mn, bottom: mx, })
  }
}

///|
fn tmpl_remap_sqref_node(
  _tree : Tree,
  node : @xml.Node,
  row_map : TmplSheetRowMap,
) -> (Bool, Array[@xml.SourceChange]) raise @failure.Failure {
  guard node.attribute("sqref") is Some(sqref) else { return (false, []) }
  let mapped : Array[String] = []
  for tok in sqref.split(" ") {
    let s = tok.trim().to_owned()
    if !s.is_empty() && tmpl_remap_range(row_map, Range::parse(s)) is Some(next) {
      mapped.push(next.name())
    }
  }
  if mapped.is_empty() {
    (true, [])
  } else {
    (false, metadata_changes(node, [("sqref", mapped.join(" "))]))
  }
}

///|
fn tmpl_rebuild_sheet_xml(
  sheet : Sheet,
  emitted_rows : Array[TmplEmittedRow],
  emitted_merges : Array[Range],
  row_map : TmplSheetRowMap,
  row_maps : Map[String, TmplSheetRowMap],
) -> (@xml.Document, Array[String]) raise @failure.Failure {
  let tree = Tree::new(sheet.document)
  let source = sheet.document.source()
  let root = tree.root("worksheet")
  let data = tree.nodes[sheet.data]
  let prefix = data.qualified[:data.qualified.length() - 9].to_owned()
  let date_cells : Array[String] = []
  let rows_sb = StringBuilder()
  let mut max_row = 1
  let mut max_col = 1
  for er in emitted_rows {
    if er.out_row > max_row {
      max_row = er.out_row
    }
    let row_attrs = er.row_node_id
      .map(id => tmpl_copy_attrs(source, tree.nodes[id], ["r", "spans"]))
      .unwrap_or("")
    rows_sb.write_string("<\{prefix}row r=\"\{er.out_row}\"\{row_attrs}")
    if er.cells.is_empty() {
      rows_sb.write_string("/>")
      continue
    }
    rows_sb.write_string(">")
    for ec in er.cells {
      if ec.col > max_col {
        max_col = ec.col
      }
      let out_addr : Address = { row: er.out_row, column: ec.col, }
      if ec.needs_date_style {
        date_cells.push(out_addr.name())
      }
      let rewritten = if ec.is_formula {
        Some(
          tmpl_rewrite_formula(
            ec.formula,
            sheet.name.to_lower(),
            er.frames,
            row_maps,
          ),
        )
      } else {
        None
      }
      rows_sb.write_string(
        tmpl_cloned_cell_xml(tree, source, prefix, out_addr, ec, rewritten),
      )
    }
    rows_sb.write_string("</\{prefix}row>")
  }
  let ns_sb = StringBuilder()
  for (ns_prefix, uri) in data.namespaces {
    let name = if ns_prefix.is_empty() { "xmlns" } else { "xmlns:" + ns_prefix }
    ns_sb.write_string(" \{name}=\"\{escaped_attribute(uri)}\"")
  }
  let data_open = "\{data.qualified}\{tmpl_copy_attrs(source, data, [])}\{ns_sb.to_string()}"
  let data_xml = if emitted_rows.is_empty() {
    "<\{data_open}/>"
  } else {
    "<\{data_open}>\{rows_sb.to_string()}</\{data.qualified}>"
  }
  let changes : Array[@xml.SourceChange] = [
    {
      node: root.id,
      offset: data.start - root.start,
      length: data.end - data.start,
      xml: data_xml,
    },
  ]
  if tree.one(root.id, "dimension") is Some(dim) {
    let dim_ref = if emitted_rows.is_empty() {
      "A1"
    } else {
      "A1:" + Address::{ row: max_row, column: max_col, }.name()
    }
    changes.append(metadata_changes(dim, [("ref", dim_ref)]))
  }
  if tree.one(root.id, "mergeCells") is Some(mc) {
    if emitted_merges.is_empty() {
      changes.push(sheet_node_removal(tree, mc))
    } else {
      let body = emitted_merges
        .map(r => "<\{prefix}mergeCell ref=\"\{r.name()}\"/>")
        .join("")
      changes.push({
        node: root.id,
        offset: mc.start - root.start,
        length: mc.end - mc.start,
        xml: "<\{mc.qualified} count=\"\{emitted_merges.length()}\">\{body}</\{mc.qualified}>",
      })
    }
  }
  if tree.one(root.id, "hyperlinks") is Some(hl_parent) {
    for hl in tree.all(hl_parent.id, "hyperlink") {
      if hl.attribute("ref") is Some(ref_str) {
        match tmpl_remap_range(row_map, Range::parse(ref_str)) {
          Some(next) =>
            changes.append(metadata_changes(hl, [("ref", next.name())]))
          None => changes.push(sheet_node_removal(tree, hl))
        }
      }
    }
  }
  if tree.one(root.id, "dataValidations") is Some(dv_parent) {
    let dvs = tree.all(dv_parent.id, "dataValidation")
    let (removed, edits) : (Array[@xml.Node], Array[@xml.SourceChange]) = (
      [],
      [],
    )
    for dv in dvs {
      let (rem, ch) = tmpl_remap_sqref_node(tree, dv, row_map)
      if rem {
        removed.push(dv)
      } else {
        edits.append(ch)
      }
    }
    if !dvs.is_empty() && removed.length() == dvs.length() {
      changes.push(sheet_node_removal(tree, dv_parent))
    } else {
      changes.append(edits)
      for dv in removed {
        changes.push(sheet_node_removal(tree, dv))
      }
      if !removed.is_empty() && dv_parent.attribute("count") is Some(_) {
        changes.append(
          metadata_changes(dv_parent, [
            ("count", (dvs.length() - removed.length()).to_string()),
          ]),
        )
      }
    }
  }
  for cf in tree.all(root.id, "conditionalFormatting") {
    let (rem, ch) = tmpl_remap_sqref_node(tree, cf, row_map)
    if rem {
      changes.push(sheet_node_removal(tree, cf))
    } else {
      changes.append(ch)
    }
  }
  (sheet.document.edit_source(changes).0, date_cells)
}

///|
fn tmpl_clone_merges_in_frame(
  merges : Array[Range],
  lp : XlsxTemplateLoop,
  frame : TmplIterFrame,
  mapped_rows : Map[Int32, Array[Int32]],
  blank_ranges : Array[TmplRowRange],
  max_src_row : Int32,
  emitted_merges : Array[Range],
) -> Unit {
  for merge in merges {
    let in_child = lp.children.any(c => {
      merge.top >= c.openRow && merge.bottom <= c.closeRow
    })
    if merge.top >= lp.bodyStartRow &&
      merge.bottom <= lp.bodyEndRow &&
      !in_child {
      match
        tmpl_bounds_from(
          mapped_rows,
          blank_ranges,
          max_src_row,
          0,
          merge.top,
          merge.bottom,
          Some(frame),
        ) {
        Some((mt, mb)) if mt != mb || merge.left != merge.right =>
          emitted_merges.push({ ..merge, top: mt, bottom: mb, })
        _ => ()
      }
    }
  }
}

///|
fn tmpl_expand_sheet(
  sheet : Sheet,
  tmpl_sheet : XlsxTemplateSheet,
  plan : XlsxTemplatePlan,
  ctx : @template.TemplateContext,
  missing : @template.MissingPolicy,
  tz_offset : Int32,
) -> (Array[TmplEmittedRow], Array[Range], TmplSheetRowMap) raise @failure.Failure {
  let cells_by_row : Map[Int32, Array[Cell]] = Map([])
  let mut max_src_row = 0
  for row_num, _ in sheet.rows {
    if row_num > max_src_row {
      max_src_row = row_num
    }
  }
  for cr in tmpl_sheet.controlRows {
    if cr > max_src_row {
      max_src_row = cr
    }
  }
  for cell in tmpl_sorted_cells(sheet) {
    let r = cell.address.row
    if r > max_src_row {
      max_src_row = r
    }
    match cells_by_row.get(r) {
      Some(list) => list.push(cell)
      None => cells_by_row[r] = [cell]
    }
  }
  let tmpl_by_addr : Map[(Int32, Int32), XlsxTemplateCell] = Map([])
  for tc in tmpl_sheet.cells {
    tmpl_by_addr[(tc.anchor.row, tc.anchor.col)] = tc
  }
  let mapped_rows : Map[Int32, Array[Int32]] = Map([])
  let blank_ranges : Array[TmplRowRange] = []
  let loop_rows : Set[Int32] = Set([])
  for lp in tmpl_sheet.loops {
    for r = lp.openRow; r <= lp.closeRow; r = r + 1 {
      loop_rows.insert(r)
    }
  }
  let emitted_rows : Array[TmplEmittedRow] = []
  let emitted_merges : Array[Range] = []
  let frames : Array[TmplIterFrame] = []
  let next_out_row : Ref[Int32] = Ref(1)
  let total_loop_cells : Ref[Int32] = Ref(0)
  fn emit_range(
    start_row : Int32,
    end_row : Int32,
    loops : Array[XlsxTemplateLoop],
  ) -> Unit raise @failure.Failure {
    let mut loop_idx = 0
    let mut r = start_row
    while r <= end_row {
      if loop_idx < loops.length() && r == loops[loop_idx].openRow {
        let lp = loops[loop_idx]
        loop_idx += 1
        let items : Array[Json] = match ctx.resolve(lp.path) {
          None => {
            let field = lp.path.join(".")
            match missing {
              Error =>
                tmpl_reject_anchor(
                  "missing-field",
                  lp.openAnchor,
                  "Missing array field '\{field}' for #each",
                  offset=lp.openSpan.startUtf16,
                )
              Empty => {
                ctx.diagnostics.push({
                  code: "missing-field",
                  severity: "warning",
                  field,
                  message: "Missing array field for #each: '\{field}'",
                  startUtf16: lp.openSpan.startUtf16,
                  endUtf16: lp.openSpan.endUtf16,
                })
                []
              }
            }
          }
          Some(Null) => []
          Some(Array(arr)) => arr
          Some(_) =>
            tmpl_reject_anchor(
              "invalid-type",
              lp.openAnchor,
              "Expected JSON array for #each",
              offset=lp.openSpan.startUtf16,
            )
        }
        mapped_rows[lp.openRow] = []
        mapped_rows[lp.closeRow] = []
        for item in items {
          ctx.scopes.push(item)
          defer ignore(ctx.scopes.pop())
          let frame : TmplIterFrame = {
            body_start: lp.bodyStartRow,
            body_end: lp.bodyEndRow,
            out_start: next_out_row.val,
            out_end: next_out_row.val - 1,
          }
          if lp.bodyStartRow <= lp.bodyEndRow {
            frames.push(frame)
            defer ignore(frames.pop())
            emit_range(lp.bodyStartRow, lp.bodyEndRow, lp.children)
            frame.out_end = next_out_row.val - 1
            tmpl_clone_merges_in_frame(
              sheet.merges,
              lp,
              frame,
              mapped_rows,
              blank_ranges,
              max_src_row,
              emitted_merges,
            )
          } else {
            ctx.spend_unit()
          }
        }
        r = lp.closeRow + 1
        continue
      }
      let row_node_id = sheet.rows.get(r)
      let row_cells = cells_by_row.get(r).unwrap_or([])
      if row_node_id is None && row_cells.is_empty() {
        let gap_limit = if loop_idx < loops.length() {
          end_row.min(loops[loop_idx].openRow - 1)
        } else {
          end_row
        }
        let mut gap_end = r
        while gap_end < gap_limit {
          let next_r = gap_end + 1
          if sheet.rows.get(next_r) is None &&
            cells_by_row.get(next_r).unwrap_or([]).is_empty() {
            gap_end = next_r
          } else {
            break
          }
        }
        let gap_len = gap_end - r + 1
        guard next_out_row.val.to_int64() + gap_len.to_int64() - 1L <=
          WorksheetRows.to_int64() else {
          @failure.reject(
            "limit-exceeded", "Expanded template rows exceed worksheet row limit",
          )
        }
        blank_ranges.push({
          src_start: r,
          src_end: gap_end,
          out_start: next_out_row.val,
        })
        next_out_row.val += gap_len
        r = gap_end + 1
        continue
      }
      if !frames.is_empty() {
        ctx.spend_unit()
      }
      let out_row = next_out_row.val
      next_out_row.val += 1
      match mapped_rows.get(r) {
        Some(list) => list.push(out_row)
        None => mapped_rows[r] = [out_row]
      }
      let em_cells : Array[TmplEmittedCell] = []
      for cell in row_cells {
        if !frames.is_empty() {
          total_loop_cells.val += 1
          guard total_loop_cells.val <= 100000 else {
            @failure.reject(
              "limit-exceeded", "Expanded template cells exceed 100000 limit",
            )
          }
        }
        match tmpl_by_addr.get((r, cell.address.column)) {
          Some(tc) => {
            let (val, needs_date) = tmpl_eval_cell(
              tc, ctx, plan, missing, tz_offset, out_row,
            )
            em_cells.push({
              col: cell.address.column,
              src_cell: cell,
              style: cell.style,
              is_formula: false,
              formula: "",
              modified: true,
              value: val,
              needs_date_style: needs_date,
            })
          }
          None =>
            em_cells.push({
              col: cell.address.column,
              src_cell: cell,
              style: cell.style,
              is_formula: cell.formula is Some(_),
              formula: cell.formula.unwrap_or(""),
              modified: false,
              value: if cell.formula is Some(_) {
                Blank
              } else {
                cell.value
              },
              needs_date_style: false,
            })
        }
      }
      emitted_rows.push({
        out_row,
        row_node_id,
        cells: em_cells,
        frames: frames.copy(),
      })
      r += 1
    }
  }
  emit_range(1, max_src_row, tmpl_sheet.loops)
  let row_map : TmplSheetRowMap = {
    has_loops: true,
    max_src_row,
    total_delta: next_out_row.val - 1 - max_src_row,
    mapped_rows,
    blank_ranges,
    loop_rows,
  }
  for merge in sheet.merges {
    if !tmpl_sheet.loops.any(c => {
        merge.top >= c.openRow && merge.bottom <= c.closeRow
      }) {
      if tmpl_remap_range(row_map, merge) is Some(next) &&
        (next.top != next.bottom || next.left != next.right) {
        emitted_merges.push(next)
      }
    }
  }
  (emitted_rows, emitted_merges, row_map)
}
