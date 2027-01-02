///|
let footnote_top_gap : Double = 10.0

///|
let footnote_between_gap : Double = 4.0

///|
let float_horizontal_gap : Double = 8.0

///|
priv struct FootnoteBlock {
  block_id : @base.NodeId
  lines : ReadOnlyArray[@text.ShapedLine]
}

///|
priv struct BuildContext {
  doc : DocxLayoutDoc
  env : @fonts.LayoutFontEnv
  shape_cache : Map[ShapeCacheKey, CachedShape]
  footnote_map : Map[UInt64, FootnoteDef]
  footnote_owner : Map[UInt64, @base.NodeId]
  float_map : Map[UInt64, FloatDef]
  check_env : Bool
  hint_total_pages : Int32
  sections : Array[SectionLayoutSpec]
}

///|
fn BuildContext::shape(
  self : BuildContext,
  block_id : @base.NodeId,
  kind_tag : Int32,
  row_id : UInt64,
  item_id : UInt64,
  text : String,
  style : @text.TextStyle,
  revision : UInt64,
  width : Double,
  first_line_indent : Double,
  deps : DepAccumulator,
) -> (CachedShape, Int32) raise @base.CoreError {
  let (entry, reshaped) = shape_cached(
    self.shape_cache,
    block_id,
    kind_tag,
    row_id,
    item_id,
    text,
    style,
    revision,
    width,
    first_line_indent,
    self.env,
    self.check_env,
  )
  deps.add(entry.style_dep)
  (entry, if reshaped { 1 } else { 0 })
}

///|
fn float_insets_at_y(
  floats : Array[PlacedFloat],
  col_x : Double,
  col_width : Double,
  y : Double,
) -> (Double, Double) {
  let col_end = col_x + col_width
  let mut left_inset = 0.0
  let mut right_inset = 0.0
  for pf in floats {
    let overlaps_y = pf.y <= y + 1.0e-6 && y < pf.y + pf.height - 1.0e-6
    let overlaps_x = pf.x < col_end - 1.0e-6 && pf.x + pf.width > col_x + 1.0e-6
    if !overlaps_y || !overlaps_x {
      continue
    }
    if pf.x <= col_x + 1.0e-6 {
      let inset = pf.width + float_horizontal_gap
      if inset > left_inset {
        left_inset = inset
      }
    } else {
      let inset = pf.width + float_horizontal_gap
      if inset > right_inset {
        right_inset = inset
      }
    }
  }
  (left_inset, right_inset)
}

///|
fn effective_col_width(
  col_width : Double,
  left_inset : Double,
  right_inset : Double,
) -> Double {
  let w = col_width - left_inset - right_inset
  if w > 24.0 {
    w
  } else {
    24.0
  }
}

///|
fn table_row_total_cols(row : TableRowDef) -> Int32 {
  let mut total = 0
  for cell in row.cells {
    total += if cell.grid_span >= 1 { cell.grid_span } else { 1 }
  }
  if total > 0 {
    total
  } else {
    1
  }
}

///|
fn table_cell_span_width(
  col_widths : ReadOnlyArray[Double],
  start_col : Int32,
  grid_span : Int32,
  total_cols : Int32,
  avail_col_width : Double,
) -> Double {
  let span = if grid_span >= 1 { grid_span } else { 1 }
  let fallback = {
    let denom = if col_widths.length() > 0 {
      col_widths.length()
    } else if total_cols > 0 {
      total_cols
    } else {
      1
    }
    let w = avail_col_width / denom.to_double()
    if w > 24.0 {
      w
    } else {
      24.0
    }
  }
  let mut sum = 0.0
  for c in start_col..<(start_col + span) {
    if c >= 0 && c < col_widths.length() && col_widths[c] > 0.0 {
      sum += col_widths[c]
    } else {
      sum += fallback
    }
  }
  if sum > 24.0 {
    sum
  } else {
    24.0
  }
}

///|
fn row_has_vmerge_continue_in_cols(
  row : TableRowDef,
  cols : Map[Int32, Bool],
) -> Bool {
  let mut g = 0
  for cell in row.cells {
    let span = if cell.grid_span >= 1 { cell.grid_span } else { 1 }
    if cell.v_merge == MergeContinue {
      for c in g..<(g + span) {
        if cols.contains(c) {
          return true
        }
      }
    }
    g += span
  }
  false
}

///|
fn vmerge_group_end(
  body_rows : ReadOnlyArray[TableRowDef],
  start_row : Int32,
) -> Int32 {
  let active : Map[Int32, Bool] = Map([])
  let mut g = 0
  for cell in body_rows[start_row].cells {
    let span = if cell.grid_span >= 1 { cell.grid_span } else { 1 }
    if cell.v_merge == MergeRestart {
      for c in g..<(g + span) {
        active[c] = true
      }
    }
    g += span
  }
  if active.is_empty() {
    return start_row + 1
  }
  let mut end = start_row + 1
  while end < body_rows.length() &&
        row_has_vmerge_continue_in_cols(body_rows[end], active) {
    end += 1
  }
  end
}

///|
priv struct ShapedRow {
  height : Double
  cells : Array[(Double, CachedShape)]
}

///|
fn measure_table_row(
  ctx : BuildContext,
  table_id : @base.NodeId,
  row : TableRowDef,
  col_widths : ReadOnlyArray[Double],
  row_padding : Double,
  avail_col_width : Double,
  deps : DepAccumulator,
) -> (ShapedRow, Int32) raise @base.CoreError {
  let mut reshaped = 0
  let mut max_h = 0.0
  let cells : Array[(Double, CachedShape)] = []
  let cell_count = row.cells.length()
  let total_cols = table_row_total_cols(row)
  let mut col_cursor = 0
  let mut x_off = 0.0
  for ci in 0..<cell_count {
    let cell = row.cells[ci]
    let span = if cell.grid_span >= 1 { cell.grid_span } else { 1 }
    let cw = table_cell_span_width(
      col_widths, col_cursor, span, total_cols, avail_col_width,
    )
    if cell.v_merge != MergeContinue {
      let inner_w = if cw - 2.0 * row_padding > 12.0 {
        cw - 2.0 * row_padding
      } else {
        12.0
      }
      let (shaped, delta) = ctx.shape(
        table_id,
        2,
        row.id,
        ci.to_uint64(),
        cell.text,
        cell.style,
        cell.revision,
        inner_w,
        0.0,
        deps,
      )
      reshaped += delta
      if shaped.paragraph.total_height > max_h {
        max_h = shaped.paragraph.total_height
      }
      cells.push((x_off, shaped))
    }
    col_cursor += span
    x_off += cw
  }
  ({ height: max_h + 2.0 * row_padding, cells, }, reshaped)
}

///|
fn place_table_row(
  out : Array[PlacedLine],
  table_id : @base.NodeId,
  row : ShapedRow,
  origin_x : Double,
  origin_y : Double,
  row_padding : Double,
  kind : PlacedLineKind,
) -> Unit {
  for entry in row.cells {
    let (cell_x_off, shaped) = entry
    let mut ly = origin_y + row_padding
    for line in shaped.paragraph.lines {
      out.push({
        block_id: table_id,
        x: origin_x + cell_x_off + row_padding,
        y: ly,
        width: line.width,
        height: line.height,
        line,
        kind,
      })
      ly += line.height
    }
  }
}

///|
fn next_block_min_height(
  ctx : BuildContext,
  next_idx : Int32,
  col_width : Double,
  deps : DepAccumulator,
) -> (Double, Int32) raise @base.CoreError {
  if next_idx < 0 || next_idx >= ctx.doc.blocks.length() {
    return (0.0, 0)
  }
  match doc_block_at(ctx.doc, next_idx) {
    SectionBreak(..) => (0.0, 0)
    Paragraph(
      id~,
      text~,
      style~,
      space_before~,
      first_line_indent~,
      revision~,
      ..
    ) => {
      let (shaped, r) = ctx.shape(
        id, 0, 0UL, 0UL, text, style, revision, col_width, first_line_indent, deps,
      )
      let first_h = if shaped.paragraph.lines.is_empty() {
        0.0
      } else {
        shaped.paragraph.lines[0].height
      }
      (space_before + first_h, r)
    }
    Table(id~, header_rows~, body_rows~, col_widths~, row_padding~, ..) => {
      let mut total_h = 0.0
      let mut reshaped = 0
      for hr in header_rows {
        let (row, r) = measure_table_row(
          ctx, id, hr, col_widths, row_padding, col_width, deps,
        )
        total_h += row.height
        reshaped += r
      }
      if !body_rows.is_empty() {
        let (row, r) = measure_table_row(
          ctx,
          id,
          body_rows[0],
          col_widths,
          row_padding,
          col_width,
          deps,
        )
        total_h += row.height
        reshaped += r
      }
      (total_h, reshaped)
    }
  }
}

///|
fn build_single_page(
  ctx : BuildContext,
  page_number : Int32,
  entry_state : PageContinuationState,
) -> (PageLayout, Int32, Int32) raise @base.CoreError {
  let section_index = entry_state.section_index
  let spec = if section_index >= 0 && section_index < ctx.sections.length() {
    ctx.sections[section_index]
  } else {
    ctx.doc.initial_section
  }
  let is_even = page_number % 2 == 0
  let margin_l = spec.margin_left(is_even)
  let content_w = spec.content_width(is_even)
  let cols = spec.column_count()
  let col_w = spec.column_width(is_even)
  let body_top_y = spec.margin_top
  let max_body_bottom_y = spec.page_height - spec.margin_bottom
  let deps = DepAccumulator::new()
  let body_lines : Array[PlacedLine] = []
  let placed_floats : Array[PlacedFloat] = []
  let footnote_blocks : Array[FootnoteBlock] = []
  let next_pending_footnotes : Array[(UInt64, UInt64)] = []
  let next_pending_floats : Array[(UInt64, UInt64)] = []
  let mut footnote_used_h = 0.0
  let mut max_body_used_y = body_top_y
  let mut reshaped = 0
  let mut visited_blocks = 0
  let mut last_visited_idx = -1
  let mut placed_any = false
  let mut cur_col = 0
  let mut cur_y = body_top_y
  let mark_visited = (idx : Int32) => {
    if idx != last_visited_idx {
      last_visited_idx = idx
      visited_blocks += 1
    }
  }
  let eff_bottom = () => max_body_bottom_y - footnote_used_h
  let col_origin_x = (col : Int32) => {
    margin_l + col.to_double() * (col_w + spec.column_gap)
  }
  let try_place_footnote = (fn_def : FootnoteDef, force_if_empty : Bool) => {
    let owner_id = match ctx.footnote_owner.get(fn_def.id) {
      Some(oid) => oid
      None => @base.NodeId::new(0UL)
    }
    let (shaped, r) = ctx.shape(
      owner_id,
      1,
      0UL,
      fn_def.id,
      fn_def.text,
      fn_def.style,
      fn_def.revision,
      content_w,
      0.0,
      deps,
    )
    reshaped += r
    let gap = if footnote_blocks.is_empty() {
      footnote_top_gap
    } else {
      footnote_between_gap
    }
    let needed = shaped.paragraph.total_height + gap
    let used_top = if max_body_used_y > cur_y { max_body_used_y } else { cur_y }
    let avail = max_body_bottom_y - used_top - footnote_used_h
    if needed <= avail + 1.0e-6 ||
      (force_if_empty && footnote_blocks.is_empty() && !placed_any) {
      footnote_used_h += needed
      footnote_blocks.push({
        block_id: owner_id,
        lines: shaped.paragraph.lines,
      })
      placed_any = true
      true
    } else {
      false
    }
  }
  // 1. Drain carried-over pending footnotes.
  for item in entry_state.pending_footnote_ids {
    let (fid, _) = item
    match ctx.footnote_map.get(fid) {
      Some(fn_def) => {
        let placed = try_place_footnote(fn_def, true)
        if !placed {
          next_pending_footnotes.push((fn_def.id, fn_def.revision))
        }
      }
      None => ()
    }
  }
  // 2. Drain carried-over pending floats into column 0.
  let mut pending_float_y = body_top_y
  for item in entry_state.pending_float_ids {
    let (fl_id, _) = item
    match ctx.float_map.get(fl_id) {
      Some(f_def) => {
        let avail = eff_bottom() - pending_float_y
        if f_def.height <= avail + 1.0e-6 || placed_floats.is_empty() {
          let fx = if f_def.align_right {
            margin_l + col_w - f_def.width
          } else {
            margin_l
          }
          placed_floats.push({
            float_id: f_def.id,
            x: fx,
            y: pending_float_y,
            width: f_def.width,
            height: f_def.height,
          })
          pending_float_y += f_def.height + 4.0
          placed_any = true
        } else {
          next_pending_floats.push((f_def.id, f_def.revision))
        }
      }
      None => ()
    }
  }
  // 3. Flow document blocks across columns until page ends or doc ends.
  let total_blocks = ctx.doc.blocks.length()
  let mut block_idx = entry_state.block_index
  let mut intra_offset = entry_state.intra_offset
  let mut next_section_index = section_index
  let block_start_idx = block_idx
  let mut block_end_idx = block_idx - 1
  while block_idx < total_blocks {
    let block = doc_block_at(ctx.doc, block_idx)
    match block {
      SectionBreak(spec=next_spec, ..) => {
        mark_visited(block_idx)
        block_end_idx = block_idx
        let _ = next_spec
        block_idx += 1
        intra_offset = 0
        next_section_index = section_index + 1
        break
      }
      Paragraph(
        id~,
        text~,
        style~,
        space_before~,
        space_after~,
        first_line_indent~,
        keep_next~,
        keep_lines~,
        footnotes~,
        floats~,
        revision~,
      ) => {
        mark_visited(block_idx)
        let cx = col_origin_x(cur_col)
        let col_empty = cur_y <= body_top_y + 1.0e-6
        let start_y = if col_empty { cur_y } else { cur_y + space_before }
        let (li0, ri0) = float_insets_at_y(placed_floats, cx, col_w, start_y)
        let eff_w0 = effective_col_width(col_w, li0, ri0)
        let (shaped0, r0) = ctx.shape(
          id, 0, 0UL, 0UL, text, style, revision, eff_w0, first_line_indent, deps,
        )
        reshaped += r0
        let lines0 = shaped0.paragraph.lines
        if intra_offset >= lines0.length() {
          block_end_idx = block_idx
          block_idx += 1
          intra_offset = 0
          continue
        }
        let first_line_h = lines0[intra_offset].height
        let mut required_h = if intra_offset == 0 && keep_lines {
          shaped0.paragraph.total_height
        } else {
          first_line_h
        }
        if intra_offset == 0 && keep_next && block_idx + 1 < total_blocks {
          let (next_h, rn) = next_block_min_height(
            ctx,
            block_idx + 1,
            col_w,
            deps,
          )
          reshaped += rn
          required_h += next_h
        }
        let avail_h = eff_bottom() - start_y
        if required_h > avail_h + 1.0e-6 &&
          (!col_empty || (placed_any && cur_col > 0)) {
          if cur_col + 1 < cols {
            cur_col += 1
            cur_y = body_top_y
            continue
          }
          break
        }
        // Paragraph begins/continues here; place anchored floats before shaping final lines.
        let mut placed_new_float = false
        if intra_offset == 0 && !floats.is_empty() {
          let mut fl_y = start_y
          for f_def in floats {
            if fl_y + f_def.height <= eff_bottom() + 1.0e-6 ||
              (!placed_any && placed_floats.is_empty()) {
              let fx = if f_def.align_right {
                cx + col_w - f_def.width
              } else {
                cx
              }
              placed_floats.push({
                float_id: f_def.id,
                x: fx,
                y: fl_y,
                width: f_def.width,
                height: f_def.height,
              })
              fl_y += f_def.height + 4.0
              placed_new_float = true
            } else {
              next_pending_floats.push((f_def.id, f_def.revision))
            }
          }
        }
        let (li, ri, shaped_para) = if placed_new_float {
          let (li1, ri1) = float_insets_at_y(placed_floats, cx, col_w, start_y)
          let eff_w1 = effective_col_width(col_w, li1, ri1)
          if eff_w1 != eff_w0 {
            let (s1, r1) = ctx.shape(
              id, 0, 0UL, 0UL, text, style, revision, eff_w1, first_line_indent,
              deps,
            )
            reshaped += r1
            (li1, ri1, s1.paragraph)
          } else {
            (li1, ri1, shaped0.paragraph)
          }
        } else {
          (li0, ri0, shaped0.paragraph)
        }
        let lines = shaped_para.lines
        let was_start_of_para = intra_offset == 0
        let mut line_idx = intra_offset
        let mut y = start_y
        let mut placed_in_para = 0
        while line_idx < lines.length() {
          let line = lines[line_idx]
          if placed_in_para > 0 && y + line.height > eff_bottom() + 1.0e-6 {
            break
          }
          body_lines.push({
            block_id: id,
            x: cx + li,
            y,
            width: line.width,
            height: line.height,
            line,
            kind: Body,
          })
          y += line.height
          if y > max_body_used_y {
            max_body_used_y = y
          }
          line_idx += 1
          placed_in_para += 1
          placed_any = true
        }
        let _ = ri
        cur_y = y
        block_end_idx = block_idx
        if was_start_of_para && placed_in_para > 0 {
          for fn_def in footnotes {
            let placed = try_place_footnote(fn_def, false)
            if !placed {
              next_pending_footnotes.push((fn_def.id, fn_def.revision))
            }
          }
        }
        if line_idx >= lines.length() {
          cur_y += space_after
          block_idx += 1
          intra_offset = 0
        } else {
          intra_offset = line_idx
          if cur_col + 1 < cols {
            cur_col += 1
            cur_y = body_top_y
            continue
          }
          break
        }
      }
      Table(id~, header_rows~, body_rows~, col_widths~, row_padding~, ..) => {
        mark_visited(block_idx)
        let cx = col_origin_x(cur_col)
        let col_empty = cur_y <= body_top_y + 1.0e-6
        let shaped_headers : Array[ShapedRow] = []
        let mut headers_h = 0.0
        for hr in header_rows {
          let (sr, r) = measure_table_row(
            ctx, id, hr, col_widths, row_padding, col_w, deps,
          )
          reshaped += r
          shaped_headers.push(sr)
          headers_h += sr.height
        }
        if body_rows.is_empty() {
          if headers_h > eff_bottom() - cur_y + 1.0e-6 && !col_empty {
            if cur_col + 1 < cols {
              cur_col += 1
              cur_y = body_top_y
              continue
            }
            break
          }
          for sr in shaped_headers {
            place_table_row(
              body_lines,
              id,
              sr,
              cx,
              cur_y,
              row_padding,
              TableHeader,
            )
            cur_y += sr.height
          }
          if cur_y > max_body_used_y {
            max_body_used_y = cur_y
          }
          placed_any = true
          block_end_idx = block_idx
          block_idx += 1
          intra_offset = 0
          continue
        }
        let mut row_idx = intra_offset
        if row_idx >= body_rows.length() {
          block_end_idx = block_idx
          block_idx += 1
          intra_offset = 0
          continue
        }
        let (first_body_row, rf) = measure_table_row(
          ctx,
          id,
          body_rows[row_idx],
          col_widths,
          row_padding,
          col_w,
          deps,
        )
        reshaped += rf
        let min_table_h = headers_h + first_body_row.height
        if min_table_h > eff_bottom() - cur_y + 1.0e-6 && !col_empty {
          if cur_col + 1 < cols {
            cur_col += 1
            cur_y = body_top_y
            continue
          }
          break
        }
        // Repeat table header rows at the top of the initial slice AND every continuation page/column.
        for sr in shaped_headers {
          place_table_row(
            body_lines,
            id,
            sr,
            cx,
            cur_y,
            row_padding,
            TableHeader,
          )
          cur_y += sr.height
        }
        let mut placed_rows = 0
        while row_idx < body_rows.length() {
          let sr = if placed_rows == 0 {
            first_body_row
          } else {
            let (measured, r) = measure_table_row(
              ctx,
              id,
              body_rows[row_idx],
              col_widths,
              row_padding,
              col_w,
              deps,
            )
            reshaped += r
            measured
          }
          if placed_rows > 0 {
            let group_end = vmerge_group_end(body_rows, row_idx)
            if group_end > row_idx + 1 {
              let mut group_h = sr.height
              for gri in (row_idx + 1)..<group_end {
                let (gm, gr) = measure_table_row(
                  ctx,
                  id,
                  body_rows[gri],
                  col_widths,
                  row_padding,
                  col_w,
                  deps,
                )
                reshaped += gr
                group_h += gm.height
              }
              let fresh_avail = max_body_bottom_y - body_top_y - headers_h
              if cur_y + group_h > eff_bottom() + 1.0e-6 &&
                group_h <= fresh_avail + 1.0e-6 {
                break
              }
            }
            if cur_y + sr.height > eff_bottom() + 1.0e-6 {
              break
            }
          }
          place_table_row(body_lines, id, sr, cx, cur_y, row_padding, TableCell)
          cur_y += sr.height
          row_idx += 1
          placed_rows += 1
          placed_any = true
        }
        if cur_y > max_body_used_y {
          max_body_used_y = cur_y
        }
        block_end_idx = block_idx
        if row_idx >= body_rows.length() {
          block_idx += 1
          intra_offset = 0
        } else {
          intra_offset = row_idx
          if cur_col + 1 < cols {
            cur_col += 1
            cur_y = body_top_y
            continue
          }
          break
        }
      }
    }
  }
  // 4. Position accepted footnotes anchored at the bottom margin.
  let footnote_lines : Array[PlacedLine] = []
  if !footnote_blocks.is_empty() {
    let mut fy = max_body_bottom_y - footnote_used_h + footnote_top_gap
    for i in 0..<footnote_blocks.length() {
      let fb = footnote_blocks[i]
      if i > 0 {
        fy += footnote_between_gap
      }
      for line in fb.lines {
        footnote_lines.push({
          block_id: fb.block_id,
          x: margin_l,
          y: fy,
          width: line.width,
          height: line.height,
          line,
          kind: Footnote,
        })
        fy += line.height
      }
    }
  }
  // 5. Render headers and footers with PAGE / NUMPAGES tokens.
  let uses_numpages = template_uses_numpages(spec.header_template) ||
    template_uses_numpages(spec.footer_template)
  let render_total = if ctx.hint_total_pages > 0 {
    ctx.hint_total_pages
  } else {
    1
  }
  let header_lines = shape_header_or_footer(
    spec.header_template,
    spec.header_style,
    Header,
    page_number,
    render_total,
    margin_l,
    header_start_y(spec),
    content_w,
    ctx.env,
    deps,
  )
  let footer_lines = shape_header_or_footer(
    spec.footer_template,
    spec.footer_style,
    Footer,
    page_number,
    render_total,
    margin_l,
    footer_start_y(spec),
    content_w,
    ctx.env,
    deps,
  )
  // 6. Compute exact exit continuation state for the next page.
  let next_is_even = (page_number + 1) % 2 == 0
  let next_spec = if next_section_index >= 0 &&
    next_section_index < ctx.sections.length() {
    ctx.sections[next_section_index]
  } else {
    spec
  }
  let exit_state : PageContinuationState = {
    block_index: block_idx,
    intra_offset,
    section_index: next_section_index,
    pending_footnote_ids: ReadOnlyArray::from_array(next_pending_footnotes),
    pending_float_ids: ReadOnlyArray::from_array(next_pending_floats),
    is_even_page: next_is_even,
    page_geometry_digest: next_spec.geometry_digest(next_is_even),
  }
  let (used_faces, missed_cps, family_hints, style_deps) = deps.finalize()
  let page : PageLayout = {
    page_number,
    section_index,
    entry_state,
    exit_state,
    block_start_idx,
    block_end_idx,
    uses_numpages,
    header_lines,
    body_lines: ReadOnlyArray::from_array(body_lines),
    footnote_lines: ReadOnlyArray::from_array(footnote_lines),
    footer_lines,
    floats: ReadOnlyArray::from_array(placed_floats),
    used_faces,
    missed_codepoints: missed_cps,
    family_hints,
    style_deps,
    env_primary_family: ctx.env.primary_family,
    env_fallback_families: ctx.env.fallback_families,
    env_language: ctx.env.language,
    env_compat_mode: ctx.env.compat_mode,
    env_shaping_flags: ctx.env.shaping_flags,
    numpages_rendered: render_total,
  }
  (page, visited_blocks, reshaped)
}
