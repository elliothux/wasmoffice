///|
/// PPTX `<a:tbl>` table grid and cell text projection into WOSC v2 `@scene.DrawNode`s.

///|
fn compute_axis_spans(
  raw_sizes : Array[Int64],
  total_pt : Double,
) -> (Array[Double], Array[Double]) {
  let count = raw_sizes.length()
  let offsets : Array[Double] = Array(capacity=count)
  let spans : Array[Double] = Array(capacity=count)
  if count == 0 {
    return (offsets, spans)
  }
  let mut sum_emu = 0L
  for s in raw_sizes {
    if s > 0L {
      sum_emu += s
    }
  }
  let mut cur = 0.0
  for i in 0..<count {
    offsets.push(cur)
    let w = if sum_emu > 0L && raw_sizes[i] > 0L {
      total_pt * raw_sizes[i].to_double() / sum_emu.to_double()
    } else if sum_emu > 0L {
      0.0
    } else {
      total_pt / count.to_double()
    }
    spans.push(w)
    cur += w
  }
  (offsets, spans)
}

///|
fn project_table_shape(
  spec : PptxSlideViewSpec,
  theme : @pmodel.ThemeModel,
  table : @pmodel.TableModel,
  rect : @scene.Rect,
  slide_index : Int32,
  shape_ordinal : Int32,
  region_id : UInt64,
  font_env : @fonts.LayoutFontEnv,
  deps : FontDepTrackers,
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
) -> Result[Unit, String] {
  let num_rows = table.row_count()
  let num_cols = table.col_count()
  if num_rows <= 0 || num_cols <= 0 {
    return Ok(())
  }
  let col_raw : Array[Int64] = Array(capacity=num_cols)
  for c in 0..<num_cols {
    if c < table.col_widths_emu.length() {
      col_raw.push(table.col_widths_emu[c])
    } else {
      col_raw.push(0L)
    }
  }
  let row_raw : Array[Int64] = Array(capacity=num_rows)
  for r in 0..<num_rows {
    row_raw.push(table.rows[r].height_emu)
  }
  let (col_offsets, col_widths) = compute_axis_spans(col_raw, rect.w)
  let (row_offsets, row_heights) = compute_axis_spans(row_raw, rect.h)
  let text_color = resolve_shape_color(
    theme,
    @pmodel.ThemeScheme(slot="tx1"),
    pptx_default_text,
  )
  let pad = (spec.shape_padding_pt * 0.5).min(4.0)
  for r in 0..<num_rows {
    let row = table.rows[r]
    for c in 0..<row.cells.length() {
      let cell = row.cells[c]
      if cell.h_merge || cell.v_merge || c >= num_cols {
        continue
      }
      let span_c = cell.grid_span.max(1).min(num_cols - c)
      let span_r = cell.row_span.max(1).min(num_rows - r)
      let mut cell_w = 0.0
      for dc in 0..<span_c {
        cell_w += col_widths[c + dc]
      }
      let mut cell_h = 0.0
      for dr in 0..<span_r {
        cell_h += row_heights[r + dr]
      }
      let cell_rect : @scene.Rect = {
        x: rect.x + col_offsets[c],
        y: rect.y + row_offsets[r],
        w: cell_w.max(0.0),
        h: cell_h.max(0.0),
      }
      if cell.fill is Some(fc) {
        let fill_color = resolve_shape_color(theme, fc, pptx_slide_bg)
        let fid = match
          make_table_cell_node_id(
            sub_kind_table_cell_fill, slide_index, shape_ordinal, r, c,
          ) {
          Ok(id) => id
          Err(e) => return Err(e)
        }
        match
          insert_unique_node(nodes, resources, {
            id: fid,
            region_id,
            spatial_id: 1U,
            clip_id: 0U,
            style_id: 0U,
            z_order: 10,
            bounds: cell_rect,
            resource_refs: [],
            op: @scene.FillRect(rect=cell_rect, color=fill_color),
          }) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      let sid = match
        make_table_cell_node_id(
          sub_kind_table_cell_stroke, slide_index, shape_ordinal, r, c,
        ) {
        Ok(id) => id
        Err(e) => return Err(e)
      }
      match
        insert_unique_node(nodes, resources, {
          id: sid,
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 11,
          bounds: cell_rect,
          resource_refs: [],
          op: @scene.StrokeRect(
            rect=cell_rect,
            stroke_w=0.75,
            color=pptx_chart_border,
            raster_mode=@scene.Integer,
          ),
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      if !cell.paragraphs.is_empty() {
        let origin_x = cell_rect.x + pad
        let mut cur_y = cell_rect.y + pad
        let max_w = (cell_rect.w - pad * 2.0).max(12.0)
        let max_h = (cell_rect.h - pad * 2.0).max(0.0)
        let mut run_slot = 0
        for p_idx in 0..<cell.paragraphs.length() {
          let text = cell.paragraphs[p_idx]
          if text.is_empty() {
            cur_y += spec.label_style.font_size_pt *
              spec.label_style.line_height_mult
            continue
          }
          let shaped = @text.shape_and_break_paragraph(
            text,
            spec.label_style,
            max_w,
            font_env,
          ) catch {
            err => return Err("shape_failed: \{Repr(err)}")
          }
          record_shaped_deps(shaped, deps.label_faces, deps.label_missed)
          for line in shaped.lines {
            if max_h > 0.0 &&
              cur_y - (cell_rect.y + pad) >= max_h &&
              run_slot > 0 {
              break
            }
            let glyphs = line.glyphs
            let font_size = (line.ascent + line.descent).max(1.0)
            let baseline_y = cur_y + line.ascent
            let mut idx = 0
            while idx < glyphs.length() && run_slot < max_table_text_runs {
              let face_id = glyphs[idx].face_id
              let face_ver = glyphs[idx].face_version
              let run : Array[@scene.GlyphPos] = []
              let mut min_x = origin_x + glyphs[idx].x
              let mut max_x = min_x + glyphs[idx].advance.max(0.0)
              while idx < glyphs.length() &&
                    glyphs[idx].face_id == face_id &&
                    glyphs[idx].face_version == face_ver {
                let g = glyphs[idx]
                let gx = origin_x + g.x
                let gy = baseline_y + g.y
                if gx < min_x {
                  min_x = gx
                }
                let right = gx + g.advance.max(0.0)
                if right > max_x {
                  max_x = right
                }
                run.push({ glyph_id: g.glyph_id, x: gx, y: gy, })
                idx += 1
              }
              let tid = match
                make_table_cell_text_node_id(
                  slide_index, shape_ordinal, r, c, run_slot,
                ) {
                Ok(id) => id
                Err(e) => return Err(e)
              }
              run_slot += 1
              let res_ref = @scene.ResourceRef::new(
                face_id,
                face_ver,
                @scene.FontFace,
              )
              match
                insert_unique_node(nodes, resources, {
                  id: tid,
                  region_id,
                  spatial_id: 1U,
                  clip_id: 0U,
                  style_id: 0U,
                  z_order: 12,
                  bounds: {
                    x: min_x,
                    y: cur_y,
                    w: (max_x - min_x).max(0.0),
                    h: line.height.max(1.0),
                  },
                  resource_refs: [res_ref],
                  op: @scene.Glyphs(
                    face_id~,
                    face_ver~,
                    font_size~,
                    color=text_color,
                    integer_snap=true,
                    glyphs=ReadOnlyArray::from_array(run),
                  ),
                }) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
            }
            cur_y += line.height
          }
        }
      }
    }
  }
  Ok(())
}
