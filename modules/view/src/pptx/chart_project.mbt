///|
/// Cache-driven PPTX chart shape projection (zero spreadsheet dependency).
/// Emits frame fill/stroke, title glyphs, X/Y axes (`TextRule`), per-point
/// `FillRect` bars or line/scatter markers keyed by `(shape_ordinal, series_idx, point_idx)`,
/// and positional category labels preserving sparse `<c:pt idx="k">` gaps.

///|
fn project_chart_shape(
  spec : PptxSlideViewSpec,
  theme : @pmodel.ThemeModel,
  shape : @pmodel.ShapeModel,
  rect : @scene.Rect,
  chart_part : String,
  rel_id : String,
  cache : @pmodel.ChartCacheData?,
  slide_index : Int32,
  shape_ordinal : Int32,
  region_id : UInt64,
  font_env : @fonts.LayoutFontEnv,
  deps : FontDepTrackers,
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
) -> Result[Unit, String] {
  let fill_color = Some(
    match shape.fill {
      Some(c) => resolve_shape_color(theme, c, pptx_chart_bg)
      None => pptx_chart_bg
    },
  )
  let stroke_color = Some(
    match shape.stroke {
      Some(c) => resolve_shape_color(theme, c, pptx_chart_border)
      None => pptx_chart_border
    },
  )
  let stroke_w = resolve_stroke_width(shape)
  match
    emit_shape_frame(
      sub_kind_chart_frame_fill, sub_kind_chart_frame_stroke, slide_index, shape_ordinal,
      region_id, rect, fill_color, stroke_color, stroke_w, nodes, resources,
    ) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let text_color = resolve_shape_color(
    theme,
    @pmodel.ThemeScheme(slot="tx1"),
    pptx_default_text,
  )
  let chart = match cache {
    Some(c) => c
    None => {
      let label = if !shape.name.is_empty() {
        shape.name
      } else if !chart_part.is_empty() {
        chart_part
      } else {
        rel_id
      }
      return emit_single_line_text(
        label,
        rect.x + spec.chart_padding_pt,
        rect.y + spec.chart_padding_pt,
        (rect.w - spec.chart_padding_pt * 2.0).max(12.0),
        spec.label_style,
        text_color,
        sub_kind_chart_title,
        slide_index,
        shape_ordinal,
        0,
        region_id,
        14,
        font_env,
        deps.label_faces,
        deps.label_missed,
        nodes,
        resources,
      )
    }
  }
  let pad = spec.chart_padding_pt
  let title_h = if chart.title.is_empty() {
    0.0
  } else {
    (spec.title_style.font_size_pt * spec.title_style.line_height_mult + 4.0).max(
      18.0,
    )
  }
  if !chart.title.is_empty() {
    match
      emit_single_line_text(
        chart.title,
        rect.x + pad,
        rect.y + pad,
        (rect.w - pad * 2.0).max(12.0),
        spec.title_style,
        text_color,
        sub_kind_chart_title,
        slide_index,
        shape_ordinal,
        0,
        region_id,
        14,
        font_env,
        deps.title_faces,
        deps.title_missed,
        nodes,
        resources,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  let left_pad = (pad + 12.0).min((rect.w * 0.25).max(pad))
  let bottom_pad = if chart.categories.is_empty() {
    pad + 4.0
  } else {
    pad +
    (spec.label_style.font_size_pt * spec.label_style.line_height_mult + 6.0)
  }
  let plot_x = rect.x + left_pad
  let plot_y = rect.y + pad + title_h
  let plot_w = (rect.w - left_pad - pad).max(1.0)
  let plot_h = (rect.h - pad - title_h - bottom_pad).max(1.0)

  let mut max_pos = 0.0
  let mut min_neg = 0.0
  let mut num_categories = chart.categories.length()
  let mut has_scatter_x = false
  let mut min_x = 0.0
  let mut max_x = 0.0
  for series in chart.series {
    let ser_plot = if series.plot_type.is_empty() {
      chart.chart_type
    } else {
      series.plot_type
    }
    if ser_plot != "scatter" && series.values.length() > num_categories {
      num_categories = series.values.length()
    }
    for v_opt in series.values {
      if v_opt is Some(v) {
        if !@scene.is_finite_double(v) {
          return Err("non_finite_chart_value")
        }
        if v > max_pos {
          max_pos = v
        }
        if v < min_neg {
          min_neg = v
        }
      }
    }
    if ser_plot == "scatter" {
      for x_opt in series.x_values {
        if x_opt is Some(xv) {
          if !@scene.is_finite_double(xv) {
            return Err("non_finite_chart_value")
          }
          if !has_scatter_x {
            min_x = xv
            max_x = xv
            has_scatter_x = true
          } else {
            if xv < min_x {
              min_x = xv
            }
            if xv > max_x {
              max_x = xv
            }
          }
        }
      }
    }
  }
  let span = if max_pos - min_neg > 0.0 { max_pos - min_neg } else { 1.0 }
  let baseline_y = plot_y + max_pos / span * plot_h
  let x_span = if has_scatter_x && max_x - min_x > 0.0 {
    max_x - min_x
  } else {
    1.0
  }

  let y_axis_id = match
    make_shape_node_id(sub_kind_chart_axis, slide_index, shape_ordinal, 0) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  match
    insert_unique_node(nodes, resources, {
      id: y_axis_id,
      region_id,
      spatial_id: 1U,
      clip_id: 0U,
      style_id: 0U,
      z_order: 12,
      bounds: { x: plot_x, y: plot_y, w: 1.0, h: plot_h, },
      resource_refs: [],
      op: @scene.TextRule(
        x0=plot_x,
        y0=plot_y,
        x1=plot_x,
        y1=plot_y + plot_h,
        thickness=1.0,
        color=pptx_axis_color,
        integer_snap=true,
      ),
    }) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let x_axis_id = match
    make_shape_node_id(sub_kind_chart_axis, slide_index, shape_ordinal, 1) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  match
    insert_unique_node(nodes, resources, {
      id: x_axis_id,
      region_id,
      spatial_id: 1U,
      clip_id: 0U,
      style_id: 0U,
      z_order: 12,
      bounds: { x: plot_x, y: baseline_y, w: plot_w, h: 1.0, },
      resource_refs: [],
      op: @scene.TextRule(
        x0=plot_x,
        y0=baseline_y,
        x1=plot_x + plot_w,
        y1=baseline_y,
        thickness=1.0,
        color=pptx_axis_color,
        integer_snap=true,
      ),
    }) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }

  let num_series = chart.series.length()
  if num_series <= 0 {
    return Ok(())
  }
  let has_cat_slots = num_categories > 0
  let cat_slot_w = if has_cat_slots {
    plot_w / num_categories.to_double()
  } else {
    plot_w
  }
  let group_pad = (cat_slot_w * 0.1).min(6.0)
  let group_w = (cat_slot_w - group_pad * 2.0).max(1.0)
  let bar_gap = if num_series > 1 { 2.0.min(group_w * 0.1) } else { 0.0 }
  let bar_w = ((group_w - bar_gap * (num_series - 1).to_double()) /
  num_series.to_double()).max(1.0)

  for series_idx in 0..<num_series {
    let series = chart.series[series_idx]
    let ser_plot = if series.plot_type.is_empty() {
      chart.chart_type
    } else {
      series.plot_type
    }
    let series_color = match series.color {
      Some(c) => resolve_shape_color(theme, c, default_series_color(series_idx))
      None =>
        resolve_shape_color(
          theme,
          @pmodel.ThemeScheme(slot=default_accent_slot(series_idx)),
          default_series_color(series_idx),
        )
    }
    if ser_plot == "scatter" {
      let count = series.values.length().min(series.x_values.length())
      let marker = 6.0.min(plot_w.min(plot_h).max(2.0))
      for point_idx in 0..<count {
        guard series.x_values[point_idx] is Some(xv) &&
          series.values[point_idx] is Some(yv) else {
          continue
        }
        let cx = if max_x - min_x > 0.0 {
          plot_x + (xv - min_x) / x_span * plot_w
        } else {
          plot_x + plot_w * 0.5
        }
        let cy = baseline_y - yv / span * plot_h
        let marker_rect : @scene.Rect = {
          x: cx - marker * 0.5,
          y: cy - marker * 0.5,
          w: marker,
          h: marker,
        }
        let node_id = match
          make_chart_bar_node_id(
            slide_index, shape_ordinal, series_idx, point_idx,
          ) {
          Ok(id) => id
          Err(e) => return Err(e)
        }
        match
          insert_unique_node(nodes, resources, {
            id: node_id,
            region_id,
            spatial_id: 1U,
            clip_id: 0U,
            style_id: 0U,
            z_order: 13,
            bounds: marker_rect,
            resource_refs: [],
            op: @scene.FillRect(rect=marker_rect, color=series_color),
          }) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      continue
    }
    if !has_cat_slots {
      continue
    }
    let is_line = ser_plot == "line"
    for point_idx in 0..<series.values.length() {
      guard series.values[point_idx] is Some(val) else { continue }
      let bar_x = plot_x +
        point_idx.to_double() * cat_slot_w +
        group_pad +
        series_idx.to_double() * (bar_w + bar_gap)
      let bar_rect : @scene.Rect = if is_line {
        let marker = bar_w.min(6.0).max(2.0)
        let center_y = baseline_y - val / span * plot_h
        {
          x: bar_x + (bar_w - marker) * 0.5,
          y: center_y - marker * 0.5,
          w: marker,
          h: marker,
        }
      } else if val >= 0.0 {
        let h = val / span * plot_h
        { x: bar_x, y: baseline_y - h, w: bar_w, h, }
      } else {
        let h = -val / span * plot_h
        { x: bar_x, y: baseline_y, w: bar_w, h, }
      }
      let node_id = match
        make_chart_bar_node_id(
          slide_index, shape_ordinal, series_idx, point_idx,
        ) {
        Ok(id) => id
        Err(e) => return Err(e)
      }
      match
        insert_unique_node(nodes, resources, {
          id: node_id,
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 13,
          bounds: bar_rect,
          resource_refs: [],
          op: @scene.FillRect(rect=bar_rect, color=series_color),
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
  }

  let label_y = plot_y + plot_h + 3.0
  for cat_idx in 0..<chart.categories.length() {
    guard chart.categories[cat_idx] is Some(cat_label) && !cat_label.is_empty() else {
      continue
    }
    let cat_x = plot_x + cat_idx.to_double() * cat_slot_w + group_pad
    match
      emit_single_line_text(
        cat_label,
        cat_x,
        label_y,
        group_w,
        spec.label_style,
        text_color,
        sub_kind_chart_label,
        slide_index,
        shape_ordinal,
        cat_idx,
        region_id,
        14,
        font_env,
        deps.label_faces,
        deps.label_missed,
        nodes,
        resources,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(())
}
