///|
/// Per-slide shape, text, placeholder, and cache-driven chart projection into
/// WOSC v2 `@scene.DrawNode` entries. Zero spreadsheet or OOXML dependencies.

///|
priv struct FontDepTrackers {
  text_faces : Map[@fonts.FontFaceRef, Bool]
  text_missed : Map[UInt32, Bool]
  title_faces : Map[@fonts.FontFaceRef, Bool]
  title_missed : Map[UInt32, Bool]
  label_faces : Map[@fonts.FontFaceRef, Bool]
  label_missed : Map[UInt32, Bool]
}

///|
fn FontDepTrackers::new() -> FontDepTrackers {
  {
    text_faces: Map([]),
    text_missed: Map([]),
    title_faces: Map([]),
    title_missed: Map([]),
    label_faces: Map([]),
    label_missed: Map([]),
  }
}

///|
fn record_shaped_deps(
  shaped : @text.ShapedParagraph,
  used_faces : Map[@fonts.FontFaceRef, Bool],
  missed_cps : Map[UInt32, Bool],
) -> Unit {
  for fref in shaped.used_faces {
    used_faces[fref] = true
  }
  for cp in shaped.missed_codepoints {
    missed_cps[cp] = true
  }
}

///|
fn emit_shaped_paragraph_nodes(
  shaped : @text.ShapedParagraph,
  origin_x : Double,
  cur_y : Double,
  max_h : Double,
  has_emitted_any : Bool,
  sub_kind : UInt64,
  slide_index : Int32,
  shape_ordinal : Int32,
  para_idx : Int32,
  region_id : UInt64,
  z_order : Int32,
  color : @scene.Rgba8,
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
  scope_slot~ : Ref[Int32]? = None,
) -> Result[(Double, Bool), String] {
  let mut y = cur_y
  let mut emitted = has_emitted_any
  let mut run_idx = 0
  for line in shaped.lines {
    if max_h > 0.0 && y - cur_y >= max_h && emitted {
      break
    }
    let glyphs = line.glyphs
    let font_size = (line.ascent + line.descent).max(1.0)
    let baseline_y = y + line.ascent
    let mut idx = 0
    while idx < glyphs.length() {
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
      let node_id = match scope_slot {
        Some(cursor) => {
          let slot = cursor.val
          cursor.val = slot + 1
          match make_shape_node_id(sub_kind, slide_index, shape_ordinal, slot) {
            Ok(id) => id
            Err(e) => return Err(e)
          }
        }
        None =>
          match
            make_text_run_node_id(
              sub_kind, slide_index, shape_ordinal, para_idx, run_idx,
            ) {
            Ok(id) => id
            Err(e) => return Err(e)
          }
      }
      run_idx += 1
      let res_ref = @scene.ResourceRef::new(face_id, face_ver, @scene.FontFace)
      match
        insert_unique_node(nodes, resources, {
          id: node_id,
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order,
          bounds: {
            x: min_x,
            y,
            w: (max_x - min_x).max(0.0),
            h: line.height.max(1.0),
          },
          resource_refs: [res_ref],
          op: @scene.Glyphs(
            face_id~,
            face_ver~,
            font_size~,
            color~,
            integer_snap=true,
            glyphs=ReadOnlyArray::from_array(run),
          ),
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      emitted = true
    }
    y += line.height
  }
  Ok((y, emitted))
}

///|
fn emit_paragraphs(
  paragraphs : ReadOnlyArray[String],
  rect : @scene.Rect,
  padding : Double,
  style : @text.TextStyle,
  color : @scene.Rgba8,
  sub_kind : UInt64,
  slide_index : Int32,
  shape_ordinal : Int32,
  region_id : UInt64,
  z_order : Int32,
  font_env : @fonts.LayoutFontEnv,
  used_faces : Map[@fonts.FontFaceRef, Bool],
  missed_cps : Map[UInt32, Bool],
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
  scope_slot~ : Ref[Int32]? = None,
) -> Result[Unit, String] {
  if paragraphs.is_empty() {
    return Ok(())
  }
  let origin_x = rect.x + padding
  let origin_y = rect.y + padding
  let max_w = (rect.w - padding * 2.0).max(12.0)
  let max_h = (rect.h - padding * 2.0).max(0.0)
  let empty_line_h = (style.font_size_pt * style.line_height_mult).max(1.0)
  let mut cur_y = origin_y
  let mut emitted_any = false
  for para_idx in 0..<paragraphs.length() {
    let text = paragraphs[para_idx]
    if max_h > 0.0 && cur_y - origin_y >= max_h && emitted_any {
      break
    }
    if text.is_empty() {
      cur_y += empty_line_h
      continue
    }
    let shaped = @text.shape_and_break_paragraph(text, style, max_w, font_env) catch {
      err => return Err("shape_failed: \{Repr(err)}")
    }
    record_shaped_deps(shaped, used_faces, missed_cps)
    let remaining_h = if max_h > 0.0 {
      (max_h - (cur_y - origin_y)).max(0.0)
    } else {
      0.0
    }
    let (next_y, next_emitted) = match
      emit_shaped_paragraph_nodes(
        shaped,
        origin_x,
        cur_y,
        remaining_h,
        emitted_any,
        sub_kind,
        slide_index,
        shape_ordinal,
        para_idx,
        region_id,
        z_order,
        color,
        nodes,
        resources,
        scope_slot~,
      ) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    cur_y = next_y
    emitted_any = next_emitted
  }
  Ok(())
}

///|
fn emit_single_line_text(
  text : String,
  x : Double,
  y : Double,
  max_w : Double,
  style : @text.TextStyle,
  color : @scene.Rgba8,
  sub_kind : UInt64,
  slide_index : Int32,
  shape_ordinal : Int32,
  slot_idx : Int32,
  region_id : UInt64,
  z_order : Int32,
  font_env : @fonts.LayoutFontEnv,
  used_faces : Map[@fonts.FontFaceRef, Bool],
  missed_cps : Map[UInt32, Bool],
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
) -> Result[Unit, String] {
  if text.is_empty() {
    return Ok(())
  }
  let shaped = @text.shape_and_break_paragraph(
    text,
    style,
    max_w.max(12.0),
    font_env,
  ) catch {
    err => return Err("shape_failed: \{Repr(err)}")
  }
  record_shaped_deps(shaped, used_faces, missed_cps)
  let _ = match
    emit_shaped_paragraph_nodes(
      shaped, x, y, 0.0, false, sub_kind, slide_index, shape_ordinal, slot_idx, region_id,
      z_order, color, nodes, resources,
    ) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  Ok(())
}

///|
fn resolve_stroke_width(shape : @pmodel.ShapeModel) -> Double {
  if shape.stroke_width_emu > 0L {
    emu_to_pt(shape.stroke_width_emu)
  } else {
    1.0
  }
}

///|
fn emit_shape_frame(
  fill_kind : UInt64,
  stroke_kind : UInt64,
  slide_index : Int32,
  shape_ordinal : Int32,
  region_id : UInt64,
  rect : @scene.Rect,
  fill_color : @scene.Rgba8?,
  stroke_color : @scene.Rgba8?,
  stroke_w : Double,
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
) -> Result[Unit, String] {
  match fill_color {
    Some(color) => {
      let id = match
        make_shape_node_id(fill_kind, slide_index, shape_ordinal, 0) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match
        insert_unique_node(nodes, resources, {
          id,
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 10,
          bounds: rect,
          resource_refs: [],
          op: @scene.FillRect(rect~, color~),
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    None => ()
  }
  match stroke_color {
    Some(color) => {
      let id = match
        make_shape_node_id(stroke_kind, slide_index, shape_ordinal, 0) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match
        insert_unique_node(nodes, resources, {
          id,
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 11,
          bounds: rect,
          resource_refs: [],
          op: @scene.StrokeRect(
            rect~,
            stroke_w~,
            color~,
            raster_mode=@scene.Integer,
          ),
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    None => ()
  }
  Ok(())
}

///|
fn project_shape(
  spec : PptxSlideViewSpec,
  theme : @pmodel.ThemeModel,
  shape : @pmodel.ShapeModel,
  slide_index : Int32,
  shape_ordinal : Int32,
  region_id : UInt64,
  viewport : @scene.ViewportSpec,
  font_env : @fonts.LayoutFontEnv,
  deps : FontDepTrackers,
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
) -> Result[Unit, String] {
  let rect = match bounds_to_rect(shape.bounds_emu) {
    Ok(r) => r
    Err(e) => return Err("\{e}: shape_id=\{shape.shape_id}")
  }
  if shape.table is Some(table) {
    return project_table_shape(
      spec, theme, table, rect, slide_index, shape_ordinal, region_id, font_env,
      deps, nodes, resources,
    )
  }
  let stroke_w = resolve_stroke_width(shape)
  let text_color = resolve_shape_color(
    theme,
    @pmodel.ThemeScheme(slot="tx1"),
    pptx_default_text,
  )
  match shape.kind {
    @pmodel.TextBox | @pmodel.Rectangle => {
      let fill_color = match shape.fill {
        Some(c) => Some(resolve_shape_color(theme, c, pptx_slide_bg))
        None => None
      }
      let stroke_color = match shape.stroke {
        Some(c) => Some(resolve_shape_color(theme, c, pptx_slide_border))
        None => None
      }
      match
        emit_shape_frame(
          sub_kind_shape_fill, sub_kind_shape_stroke, slide_index, shape_ordinal,
          region_id, rect, fill_color, stroke_color, stroke_w, nodes, resources,
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      emit_paragraphs(
        shape.paragraphs,
        rect,
        spec.shape_padding_pt,
        spec.text_style,
        text_color,
        sub_kind_text_glyphs,
        slide_index,
        shape_ordinal,
        region_id,
        12,
        font_env,
        deps.text_faces,
        deps.text_missed,
        nodes,
        resources,
      )
    }
    @pmodel.Picture(rel_id~, target_part~) => {
      let fill_color = match shape.fill {
        Some(c) => resolve_shape_color(theme, c, pptx_pic_fill)
        None => pptx_pic_fill
      }
      let stroke_color = match shape.stroke {
        Some(c) => resolve_shape_color(theme, c, pptx_pic_stroke)
        None => pptx_pic_stroke
      }
      let label_paras : ReadOnlyArray[String] = if !shape.paragraphs.is_empty() {
        shape.paragraphs
      } else if !shape.name.is_empty() {
        ReadOnlyArray::from_array([shape.name])
      } else if !target_part.is_empty() {
        ReadOnlyArray::from_array([target_part])
      } else if !rel_id.is_empty() {
        ReadOnlyArray::from_array([rel_id])
      } else {
        ReadOnlyArray::from_array([])
      }
      let (has_opacity, has_crop) = match shape.picture_style {
        Some(ps) => (ps.has_opacity(), ps.has_crop())
        None => (false, false)
      }
      if !has_opacity && !has_crop {
        match
          emit_shape_frame(
            sub_kind_shape_fill,
            sub_kind_shape_stroke,
            slide_index,
            shape_ordinal,
            region_id,
            rect,
            Some(fill_color),
            Some(stroke_color),
            stroke_w,
            nodes,
            resources,
          ) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        return emit_paragraphs(
          label_paras,
          rect,
          spec.shape_padding_pt,
          spec.label_style,
          text_color,
          sub_kind_text_glyphs,
          slide_index,
          shape_ordinal,
          region_id,
          12,
          font_env,
          deps.label_faces,
          deps.label_missed,
          nodes,
          resources,
        )
      }
      let ps = shape.picture_style.unwrap()
      let content_rect : @scene.Rect = if has_crop {
        let rem_w = 100000 - ps.crop_l - ps.crop_r
        let rem_h = 100000 - ps.crop_t - ps.crop_b
        if rem_w <= 0 || rem_h <= 0 {
          return Err("invalid_picture_crop: shape_id=\{shape.shape_id}")
        }
        let vis_w_frac = rem_w.to_double() / 100000.0
        let vis_h_frac = rem_h.to_double() / 100000.0
        let exp_w = rect.w / vis_w_frac
        let exp_h = rect.h / vis_h_frac
        {
          x: rect.x - ps.crop_l.to_double() / 100000.0 * exp_w,
          y: rect.y - ps.crop_t.to_double() / 100000.0 * exp_h,
          w: exp_w,
          h: exp_h,
        }
      } else {
        rect
      }
      let clip_rect = viewport.document_to_screen_rect(rect)
      // Keep Layer/ClipRect, picture primitives, and Restore at z_order 10 under
      // `sub_kind_pic_style` with strictly increasing contiguous sub_slots so
      // `(z_order, id)` sorting isolates opacity and crop strictly to this picture.
      // WOSC state ops do not multiply `scene.spatials[spatial_id]`, so
      // `Layer`/`ClipRect`/`Restore` carry screen-space `clip_rect` with
      // `spatial_id: 0U`, while inner leaf ops stay in document space with
      // `spatial_id: 1U`.
      let scope_op : @scene.DrawOp = if has_opacity {
        let alpha = ps.opacity_pct.to_double() / 100000.0
        @scene.Layer(
          opacity=alpha,
          blend_mode=@scene.Normal,
          clip_bounds=clip_rect,
        )
      } else {
        @scene.ClipRect(rect=clip_rect)
      }
      let cursor : Ref[Int32] = { val: 0, }
      let scope_id = match
        make_shape_node_id(
          sub_kind_pic_style,
          slide_index,
          shape_ordinal,
          cursor.val,
        ) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      cursor.val += 1
      match
        insert_unique_node(nodes, resources, {
          id: scope_id,
          region_id,
          spatial_id: 0U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 10,
          bounds: clip_rect,
          resource_refs: [],
          op: scope_op,
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let fill_id = match
        make_shape_node_id(
          sub_kind_pic_style,
          slide_index,
          shape_ordinal,
          cursor.val,
        ) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      cursor.val += 1
      match
        insert_unique_node(nodes, resources, {
          id: fill_id,
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 10,
          bounds: rect,
          resource_refs: [],
          op: @scene.FillRect(rect=content_rect, color=fill_color),
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let stroke_id = match
        make_shape_node_id(
          sub_kind_pic_style,
          slide_index,
          shape_ordinal,
          cursor.val,
        ) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      cursor.val += 1
      match
        insert_unique_node(nodes, resources, {
          id: stroke_id,
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 10,
          bounds: rect,
          resource_refs: [],
          op: @scene.StrokeRect(
            rect~,
            stroke_w~,
            color=stroke_color,
            raster_mode=@scene.Integer,
          ),
        }) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      match
        emit_paragraphs(
          label_paras,
          rect,
          spec.shape_padding_pt,
          spec.label_style,
          text_color,
          sub_kind_pic_style,
          slide_index,
          shape_ordinal,
          region_id,
          10,
          font_env,
          deps.label_faces,
          deps.label_missed,
          nodes,
          resources,
          scope_slot=Some(cursor),
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let restore_id = match
        make_shape_node_id(
          sub_kind_pic_style,
          slide_index,
          shape_ordinal,
          cursor.val,
        ) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      insert_unique_node(nodes, resources, {
        id: restore_id,
        region_id,
        spatial_id: 0U,
        clip_id: 0U,
        style_id: 0U,
        z_order: 10,
        bounds: clip_rect,
        resource_refs: [],
        op: @scene.Restore,
      })
    }
    @pmodel.SmartArt(data_part~, drawing_part~) => {
      let fill_color = Some(
        match shape.fill {
          Some(c) => resolve_shape_color(theme, c, pptx_smartart_fill)
          None => pptx_smartart_fill
        },
      )
      let stroke_color = Some(
        match shape.stroke {
          Some(c) => resolve_shape_color(theme, c, pptx_smartart_stroke)
          None => pptx_smartart_stroke
        },
      )
      match
        emit_shape_frame(
          sub_kind_shape_fill, sub_kind_shape_stroke, slide_index, shape_ordinal,
          region_id, rect, fill_color, stroke_color, stroke_w, nodes, resources,
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let fallback_label = if !shape.name.is_empty() {
        shape.name
      } else {
        match data_part {
          Some(p) => p
          None =>
            match drawing_part {
              Some(p) => p
              None => ""
            }
        }
      }
      let label_paras : ReadOnlyArray[String] = if !shape.paragraphs.is_empty() {
        shape.paragraphs
      } else if !fallback_label.is_empty() {
        ReadOnlyArray::from_array([fallback_label])
      } else {
        ReadOnlyArray::from_array([])
      }
      emit_paragraphs(
        label_paras,
        rect,
        spec.shape_padding_pt,
        spec.label_style,
        text_color,
        sub_kind_text_glyphs,
        slide_index,
        shape_ordinal,
        region_id,
        12,
        font_env,
        deps.label_faces,
        deps.label_missed,
        nodes,
        resources,
      )
    }
    @pmodel.Chart(rel_id~, chart_part~, cache~, ..) =>
      project_chart_shape(
        spec, theme, shape, rect, chart_part, rel_id, cache, slide_index, shape_ordinal,
        region_id, font_env, deps, nodes, resources,
      )
  }
}

///|
fn build_slide_window(
  spec : PptxSlideViewSpec,
  state : @pmodel.PresentationState,
  slide_index : Int32,
  font_env : @fonts.LayoutFontEnv,
  viewport : @scene.ViewportSpec,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  budget : @scene.WindowBudget,
) -> Result[
  (@scene.WindowedScene, @pmodel.SlideData, UInt64, PptxFontEnvSignature, Int32),
  String,
] {
  if !viewport.is_valid() {
    return Err("invalid_viewport")
  }
  if slide_index < 0 || slide_index >= state.slide_count() {
    return Err(
      "slide_index_out_of_bounds: index=\{slide_index}, count=\{state.slide_count()}",
    )
  }
  let slot = match state.slide_at(slide_index) {
    Some(s) => s
    None => return Err("slide_index_out_of_bounds: index=\{slide_index}")
  }
  let slide_data = match slot.loaded {
    Some(d) => d
    None => return Err("slide_not_loaded: index=\{slide_index}")
  }
  let slide_w = emu_to_pt(state.slide_width_emu())
  let slide_h = emu_to_pt(state.slide_height_emu())
  if !@scene.is_finite_double(slide_w) ||
    !@scene.is_finite_double(slide_h) ||
    slide_w <= 0.0 ||
    slide_h <= 0.0 {
    return Err("invalid_slide_dimensions")
  }
  let screen_overlays = match transform_overlays(overlays, viewport) {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  let theme = state.theme()
  let region_id = slide_region_id(slide_index)
  let spatials : Map[UInt32, @scene.Mat2D] = Map([])
  spatials[1U] = viewport.to_spatial_matrix()
  let nodes : Map[UInt64, @scene.DrawNode] = Map([])
  let resources : Map[@scene.ResourceRef, Bool] = Map([])
  let slide_rect : @scene.Rect = { x: 0.0, y: 0.0, w: slide_w, h: slide_h, }
  let bg_color = resolve_shape_color(
    theme,
    @pmodel.ThemeScheme(slot="bg1"),
    pptx_slide_bg,
  )
  let chrome_fill_id = match make_slide_chrome_node_id(slide_index, 0) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  match
    insert_unique_node(nodes, resources, {
      id: chrome_fill_id,
      region_id,
      spatial_id: 1U,
      clip_id: 0U,
      style_id: 0U,
      z_order: 0,
      bounds: slide_rect,
      resource_refs: [],
      op: @scene.FillRect(rect=slide_rect, color=bg_color),
    }) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let chrome_stroke_id = match make_slide_chrome_node_id(slide_index, 1) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  match
    insert_unique_node(nodes, resources, {
      id: chrome_stroke_id,
      region_id,
      spatial_id: 1U,
      clip_id: 0U,
      style_id: 0U,
      z_order: 1,
      bounds: slide_rect,
      resource_refs: [],
      op: @scene.StrokeRect(
        rect=slide_rect,
        stroke_w=1.0,
        color=pptx_slide_border,
        raster_mode=@scene.Integer,
      ),
    }) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let deps = FontDepTrackers::new()
  for shape_ordinal in 0..<slide_data.shapes.length() {
    let shape = slide_data.shapes[shape_ordinal]
    match
      project_shape(
        spec, theme, shape, slide_index, shape_ordinal, region_id, viewport, font_env,
        deps, nodes, resources,
      ) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  let window = @scene.WindowedScene::new(
    viewport,
    spatials,
    Map([]),
    Map([]),
    nodes,
    screen_overlays,
  )
  match check_window_budget(window, budget) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let font_sig : PptxFontEnvSignature = {
    primary_family: font_env.primary_family,
    fallback_families: font_env.fallback_families,
    language: font_env.language,
    compat_mode: font_env.compat_mode,
    shaping_flags: font_env.shaping_flags,
    text_sig: collect_style_sig(
      font_env,
      spec.text_style,
      deps.text_faces,
      deps.text_missed,
    ),
    title_sig: collect_style_sig(
      font_env,
      spec.title_style,
      deps.title_faces,
      deps.title_missed,
    ),
    label_sig: collect_style_sig(
      font_env,
      spec.label_style,
      deps.label_faces,
      deps.label_missed,
    ),
  }
  Ok(
    (
      window,
      slide_data,
      slide_data.revision,
      font_sig,
      slide_data.shapes.length(),
    ),
  )
}
