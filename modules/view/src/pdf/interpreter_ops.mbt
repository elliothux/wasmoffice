///|
/// High-level PDF painting, `/ExtGState`, `/SMask`, text run, and `Do`
/// (Image / Form XObject) emission helpers for `InterpContext`.

///|
fn InterpContext::emit_path_or_err(
  self : InterpContext,
  bounds : @scene.Rect,
  op : @scene.DrawOp,
) -> Result[Unit, String] {
  self.emit_node(NODE_TAG_PATH, bounds, op)
}

///|
fn InterpContext::paint_path(
  self : InterpContext,
  do_close : Bool,
  do_fill : Bool,
  do_stroke : Bool,
  even_odd : Bool,
) -> Result[Unit, String] {
  if do_close && !self.path_segs.is_empty() {
    self.path_segs.push(@scene.Close)
    self.cur_x = self.start_x
    self.cur_y = self.start_y
  }
  let segs = ReadOnlyArray::from_array(self.path_segs)
  let rect_only = self.path_rect_only
  let clip_eo = self.pending_clip_even_odd
  let stroke_w = (self.gs.line_width * mat_scale_factor(self.gs.ctm)).max(0.0)
  let fill_color = make_rgba(self.gs.fill_rgb, self.gs.fill_alpha)
  let stroke_color = make_rgba(self.gs.stroke_rgb, self.gs.stroke_alpha)
  if !segs.is_empty() {
    if self.mask_collector is Some(prims) {
      if prims.length() < @scene.MAX_MASK_PRIMS && (do_fill || do_stroke) {
        let color = if do_fill { fill_color } else { stroke_color }
        match rect_only {
          Some(r) => prims.push(@scene.Rect(r.x, r.y, r.w, r.h, color))
          None => prims.push(@scene.Path(even_odd, color, segs))
        }
      }
    } else if do_fill && do_stroke {
      let bounds = compute_segs_bounds(segs, stroke_w * 0.5)
      if self.gs.dash_array.is_empty() {
        let r = self.emit_path_or_err(
          bounds,
          @scene.OutlinedPath(
            stroke_w~,
            fill_color~,
            stroke_color~,
            even_odd~,
            segs~,
          ),
        )
        if r is Err(e) {
          return Err(e)
        }
      } else {
        if self.emit_path_or_err(
            bounds,
            @scene.Path(
              is_stroke=false,
              even_odd~,
              stroke_w=0.0,
              color=fill_color,
              segs~,
            ),
          )
          is Err(e) {
          return Err(e)
        }
        let scale = mat_scale_factor(self.gs.ctm)
        if self.emit_path_or_err(
            bounds,
            @scene.DashedPath(
              stroke_w~,
              color=stroke_color,
              dash_offset=self.gs.dash_phase * scale,
              dashes=self.scaled_dashes(scale),
              segs~,
            ),
          )
          is Err(e) {
          return Err(e)
        }
      }
    } else if do_fill {
      let r = match rect_only {
        Some(rect) =>
          self.emit_path_or_err(rect, @scene.FillRect(rect~, color=fill_color))
        None =>
          self.emit_path_or_err(
            compute_segs_bounds(segs, 0.0),
            @scene.Path(
              is_stroke=false,
              even_odd~,
              stroke_w=0.0,
              color=fill_color,
              segs~,
            ),
          )
      }
      if r is Err(e) {
        return Err(e)
      }
    } else if do_stroke {
      let scale = mat_scale_factor(self.gs.ctm)
      let has_dash = !self.gs.dash_array.is_empty()
      let r = match rect_only {
        Some(rect) => {
          let bounds : @scene.Rect = {
            x: rect.x - stroke_w * 0.5,
            y: rect.y - stroke_w * 0.5,
            w: rect.w + stroke_w,
            h: rect.h + stroke_w,
          }
          let op = if has_dash {
            @scene.RectangleDashedPath(
              rect~,
              stroke_w~,
              color=stroke_color,
              dash_offset=self.gs.dash_phase * scale,
              dashes=self.scaled_dashes(scale),
            )
          } else {
            @scene.StrokeRect(
              rect~,
              stroke_w~,
              color=stroke_color,
              raster_mode=@scene.Fractional,
            )
          }
          self.emit_path_or_err(bounds, op)
        }
        None => {
          let bounds = compute_segs_bounds(segs, stroke_w * 0.5)
          let op = if has_dash {
            @scene.DashedPath(
              stroke_w~,
              color=stroke_color,
              dash_offset=self.gs.dash_phase * scale,
              dashes=self.scaled_dashes(scale),
              segs~,
            )
          } else {
            @scene.Path(
              is_stroke=true,
              even_odd=false,
              stroke_w~,
              color=stroke_color,
              segs~,
            )
          }
          self.emit_path_or_err(bounds, op)
        }
      }
      if r is Err(e) {
        return Err(e)
      }
    }
    if clip_eo is Some(eo) {
      let r = match rect_only {
        Some(rect) => self.push_scope(rect, @scene.ClipRect(rect~))
        None =>
          self.push_scope(
            compute_segs_bounds(segs, 0.0),
            @scene.ClipPath(even_odd=eo, segs~),
          )
      }
      if r is Err(e) {
        return Err(e)
      }
    }
  }
  self.clear_path()
  Ok(())
}

///|
fn InterpContext::apply_ext_gstate(
  self : InterpContext,
  resources : @pdf_model.PdfValue,
  gs_name : String,
  form_depth : Int32,
) -> Result[Unit, String] {
  let (_, gdict) = match
    self.resolve_resource_entry(resources, "ExtGState", gs_name) {
    Some(v) => v
    None => return Ok(())
  }
  if gdict.dict_get("ca") is Some(v) {
    if resolve_or_null(self.container, v).as_number() is Some(a) {
      self.gs = { ..self.gs, fill_alpha: clamp01(a), }
    }
  }
  if gdict.dict_get("CA") is Some(v) {
    if resolve_or_null(self.container, v).as_number() is Some(a) {
      self.gs = { ..self.gs, stroke_alpha: clamp01(a), }
    }
  }
  if gdict.dict_get("BM") is Some(v) {
    let bm_val = resolve_or_null(self.container, v)
    let bm_name = match bm_val {
      @pdf_model.Name(s) => Some(s)
      @pdf_model.Array(items) if !items.is_empty() => items[0].as_name()
      _ => None
    }
    if bm_name is Some(name) {
      match map_pdf_blend_mode(name) {
        Some(mode) =>
          if self.replace_blend_layer(mode) is Err(e) {
            return Err(e)
          }
        None => self.record_unsupported_op("BM:/\{name}")
      }
    }
  }
  if gdict.dict_get("SMask") is Some(sm_raw) {
    let sm = resolve_or_null(self.container, sm_raw)
    match sm {
      @pdf_model.Name("None") => return self.pop_active_mask()
      @pdf_model.Dict(_) =>
        return self.push_smask_from_dict(sm, resources, form_depth)
      _ => ()
    }
  }
  Ok(())
}

///|
fn InterpContext::push_smask_from_dict(
  self : InterpContext,
  sm_dict : @pdf_model.PdfValue,
  parent_resources : @pdf_model.PdfValue,
  form_depth : Int32,
) -> Result[Unit, String] {
  if self.mask_collector is Some(_) {
    return Ok(())
  }
  if form_depth >= self.budget.max_form_depth {
    self.diagnostics.push(
      MalformedContentStream(detail="soft mask nesting exceeded max_form_depth"),
    )
    return Ok(())
  }
  let mask_kind = match sm_dict.dict_get("S") {
    Some(@pdf_model.Name("Luminosity")) => @scene.Luminosity
    _ => @scene.Alpha
  }
  let g_raw = match sm_dict.dict_get("G") {
    Some(v) => v
    None => return Ok(())
  }
  let (g_dict, g_bytes) = match g_raw {
    @pdf_model.Ref(r) => {
      self.record_ref(r)
      match
        self.cache.get_or_decode_form(
          self.container,
          r,
          self.page_index,
          self.diagnostics,
        ) {
        Some(v) => v
        None => return Ok(())
      }
    }
    @pdf_model.Stream(dict~, ..) => {
      let b = self.container.decode_stream(
        g_raw,
        max_bytes=self.budget.max_stream_bytes,
        is_content=true,
      ) catch {
        @pdf_model.UnsupportedFilter(name~) => {
          self.diagnostics.push(
            UnsupportedDecoder(obj_ref=self.page_obj_ref, filter=name),
          )
          return Ok(())
        }
        err => {
          self.diagnostics.push(MalformedContentStream(detail=err.message()))
          return Ok(())
        }
      }
      self.cache.metrics.decoded_content_streams += 1
      (dict, b)
    }
    _ => return Ok(())
  }
  let form_mat = parse_matrix_from_dict(g_dict)
  let form_res = match @pdf_model.dict_entries_get(g_dict, "Resources") {
    Some(r) => resolve_or_null(self.container, r)
    None => parent_resources
  }
  let bbox = match @pdf_model.dict_entries_get(g_dict, "BBox") {
    Some(b) => resolve_or_null(self.container, b).as_rect()
    None => None
  }
  let saved_gs = self.gs.clone()
  let saved_gs_len = self.gs_stack.length()
  let saved_min_gs = self.min_gs_depth
  let saved_tm = self.tm
  let saved_tlm = self.tlm
  let saved_collector = self.mask_collector
  let prims : Array[@scene.MaskPrim] = []
  let mask_ctm = saved_gs.ctm.multiply(form_mat)
  self.min_gs_depth = saved_gs_len
  self.gs = { ..saved_gs, ctm: mask_ctm, }
  self.mask_collector = Some(prims)
  let res = self.execute_content_stream(g_bytes, form_res, form_depth + 1)
  while self.gs_stack.length() > saved_gs_len {
    ignore(self.gs_stack.pop())
  }
  self.min_gs_depth = saved_min_gs
  self.mask_collector = saved_collector
  self.gs = saved_gs
  self.tm = saved_tm
  self.tlm = saved_tlm
  self.clear_path()
  if res is Err(e) {
    return Err(e)
  }
  let mask_bounds = match bbox {
    Some(r) => transform_rect_bounds(mask_ctm, r)
    None => self.page_rect
  }
  self.push_scope(
    mask_bounds,
    @scene.Mask(
      mask_kind~,
      mask_bounds~,
      prims=ReadOnlyArray::from_array(prims),
    ),
    is_mask=true,
  )
}

///|
fn parse_matrix_from_dict(
  dict : Array[(String, @pdf_model.PdfValue)],
) -> @scene.Mat2D {
  match @pdf_model.dict_entries_get(dict, "Matrix") {
    Some(@pdf_model.Array(items)) if items.length() == 6 =>
      match
        (
          items[0].as_number(),
          items[1].as_number(),
          items[2].as_number(),
          items[3].as_number(),
          items[4].as_number(),
          items[5].as_number(),
        ) {
        (Some(a), Some(b), Some(c), Some(d), Some(e), Some(f)) =>
          { a, b, c, d, e, f, }
        _ => @scene.Mat2D::identity()
      }
    _ => @scene.Mat2D::identity()
  }
}

///|
fn InterpContext::draw_text_bytes(
  self : InterpContext,
  raw : Bytes,
  resources : @pdf_model.PdfValue,
  font_cache : Map[String, ResolvedPdfFont],
) -> Result[Unit, String] {
  if self.mask_collector is Some(_) {
    return Ok(())
  }
  let font_name = match self.gs.font_res_name {
    Some(n) => n
    None => return Ok(())
  }
  let font = match font_cache.get(font_name) {
    Some(f) => f
    None =>
      match self.resolve_resource_entry(resources, "Font", font_name) {
        Some((_, fval)) => {
          let resolved = resolve_pdf_font(
            self.container,
            fval,
            font_name,
            self.font_env,
            self.budget,
            self.diagnostics,
            self.seen_missing_fonts,
          )
          let sig = match resolved.matched_face {
            Some(f) => (Some(f.face_id), Some(f.version))
            None => (None, None)
          }
          self.resolved_font_sigs[resolved.base_font] = sig
          font_cache[font_name] = resolved
          resolved
        }
        None => {
          if !self.seen_missing_fonts.contains(font_name) {
            self.seen_missing_fonts[font_name] = true
            self.diagnostics.push(MissingFont(font_name~))
          }
          self.resolved_font_sigs[font_name] = (None, None)
          return Ok(())
        }
      }
  }
  let code_items = font.decode_code_items(raw)
  if code_items.is_empty() {
    return Ok(())
  }
  let font_size = self.gs.font_size
  let font_size_abs = font_size.abs()
  let tz = self.gs.horiz_scale / 100.0
  let trm : @scene.Mat2D = {
    a: font_size * tz,
    b: 0.0,
    c: 0.0,
    d: font_size,
    e: 0.0,
    f: self.gs.rise,
  }
  let full = self.gs.ctm.multiply(self.tm).multiply(trm)
  let sy = (full.c * full.c + full.d * full.d).sqrt()
  let font_size_vp = if sy > 1.0e-6 { sy } else { font_size_abs.max(1.0) }
  let inv_s = 1.0 / font_size_vp
  let glyph_mat : @scene.Mat2D = {
    a: full.a * inv_s,
    b: full.b * inv_s,
    c: -full.c * inv_s,
    d: -full.d * inv_s,
    e: full.e,
    f: full.f,
  }
  let is_pure_trans = mat_is_pure_translation(glyph_mat)
  let pref_family = match font.matched_face {
    Some(f) => f.family
    None => self.font_env.primary_family
  }
  let pending : Array[(UInt64, UInt64, UInt32, Double, Double, Double, Double)] = []
  let mut cursor_x = 0.0
  let mut total_tx_ts = 0.0
  let mut total_max_ascent = font_size_vp * 0.8
  let mut total_max_descent = font_size_vp * 0.2
  for item in code_items {
    let (code, cluster) = item
    let extra_ts = self.gs.char_spacing +
      (if code == 0x20 { self.gs.word_spacing } else { 0.0 })
    let chars = @text.decode_utf16_chars(cluster)
    let resolved_list : Array[(@fonts.ResolvedGlyph, Double, Double, Double)] = Array(
      capacity=chars.length(),
    )
    let mut sum_nat_units = 0.0
    for ch in chars {
      let resolved = self.font_env.resolve_glyph(
        ch.codepoint,
        preferred_family=pref_family,
        weight=font.weight,
        italic=font.italic,
      )
      let upem = resolved.units_per_em.max(1).to_double()
      let nat_units = resolved.advance_units.to_double() / upem
      let asc = resolved.ascent.to_double() * font_size_vp / upem
      let desc = resolved.descent.to_double() * font_size_vp / upem
      if resolved.face_id != 0UL {
        self.used_faces[{
          face_id: resolved.face_id,
          version: resolved.face_version,
        }] = true
        if resolved.is_missing {
          self.missed_cps[ch.codepoint] = true
        }
        total_max_ascent = total_max_ascent.max(asc)
        total_max_descent = total_max_descent.max(desc)
      }
      sum_nat_units += nat_units
      resolved_list.push((resolved, nat_units, asc, desc))
    }
    let w0 = match font.width_for_code(code) {
      Some(w) => w / 1000.0
      None => sum_nat_units
    }
    // ISO 32000-1 §9.4.4: text-space advance tx = (w0 * Tfs + Tc + Tw) * Th.
    let code_tx_ts = (w0 * font_size_abs + extra_ts) * tz
    let extra_glyph_x = if font_size_abs > 1.0e-6 {
      extra_ts / font_size_abs * font_size_vp
    } else {
      0.0
    }
    let glyph_span_vp = w0 * font_size_vp
    let code_adv_vp = glyph_span_vp + extra_glyph_x
    if self.gs.render_mode != 3 && font_size_abs > 1.0e-6 && tz.abs() > 1.0e-6 {
      let mut sub_x = cursor_x
      let n_sub = resolved_list.length()
      for k in 0..<n_sub {
        let (resolved, nat_units, asc, desc) = resolved_list[k]
        let sub_adv = if n_sub == 1 {
          glyph_span_vp
        } else if sum_nat_units > 1.0e-6 {
          glyph_span_vp * (nat_units / sum_nat_units)
        } else {
          glyph_span_vp / n_sub.to_double()
        }
        if resolved.face_id != 0UL {
          pending.push(
            (
              resolved.face_id,
              resolved.face_version,
              resolved.glyph_id,
              sub_x,
              sub_adv.max(0.0),
              asc.max(font_size_vp * 0.8),
              desc.max(font_size_vp * 0.2),
            ),
          )
        }
        sub_x += sub_adv
      }
    }
    cursor_x += code_adv_vp
    total_tx_ts += code_tx_ts
  }
  self.tm = self.tm.multiply(@scene.Mat2D::translate(total_tx_ts, 0.0))
  if pending.is_empty() || self.gs.render_mode == 3 {
    return Ok(())
  }
  let color = make_rgba(self.gs.fill_rgb, self.gs.fill_alpha)
  if !is_pure_trans {
    let (x0, y0) = mat_apply(glyph_mat, 0.0, -total_max_ascent)
    let (x1, y1) = mat_apply(glyph_mat, cursor_x.max(0.0), -total_max_ascent)
    let (x2, y2) = mat_apply(glyph_mat, cursor_x.max(0.0), total_max_descent)
    let (x3, y3) = mat_apply(glyph_mat, 0.0, total_max_descent)
    let min_x = x0.min(x1).min(x2).min(x3)
    let max_x = x0.max(x1).max(x2).max(x3)
    let min_y = y0.min(y1).min(y2).min(y3)
    let max_y = y0.max(y1).max(y2).max(y3)
    let outer_bounds : @scene.Rect = {
      x: min_x,
      y: min_y,
      w: (max_x - min_x).max(0.0),
      h: (max_y - min_y).max(0.0),
    }
    if self.emit_node(
        NODE_TAG_SCOPE,
        outer_bounds,
        @scene.Transform(matrix=glyph_mat),
      )
      is Err(e) {
      return Err(e)
    }
    let mut idx = 0
    while idx < pending.length() {
      let (face_id, face_ver, _, first_x, _, _, _) = pending[idx]
      let run : Array[@scene.GlyphPos] = []
      let mut run_min_x = first_x
      let mut run_max_x = first_x
      let mut run_ascent = font_size_vp * 0.8
      let mut run_descent = font_size_vp * 0.2
      while idx < pending.length() &&
            pending[idx].0 == face_id &&
            pending[idx].1 == face_ver {
        let g = pending[idx]
        run.push({ glyph_id: g.2, x: g.3, y: 0.0, })
        run_min_x = run_min_x.min(g.3)
        run_max_x = run_max_x.max(g.3 + g.4)
        run_ascent = run_ascent.max(g.5)
        run_descent = run_descent.max(g.6)
        idx += 1
      }
      let res_ref = @scene.ResourceRef::new(face_id, face_ver, @scene.FontFace)
      let local_bounds : @scene.Rect = {
        x: run_min_x,
        y: -run_ascent,
        w: (run_max_x - run_min_x).max(0.0),
        h: (run_ascent + run_descent).max(1.0),
      }
      if self.emit_node(
          NODE_TAG_TEXT,
          local_bounds,
          @scene.Glyphs(
            face_id~,
            face_ver~,
            font_size=font_size_vp,
            color~,
            integer_snap=false,
            glyphs=ReadOnlyArray::from_array(run),
          ),
          resource_refs=[res_ref],
        )
        is Err(e) {
        ignore(self.emit_node(NODE_TAG_SCOPE, outer_bounds, @scene.Restore))
        return Err(e)
      }
    }
    return self.emit_node(NODE_TAG_SCOPE, outer_bounds, @scene.Restore)
  }
  let mut idx = 0
  while idx < pending.length() {
    let (face_id, face_ver, _, first_x, _, _, _) = pending[idx]
    let run : Array[@scene.GlyphPos] = []
    let mut run_min_x = first_x
    let mut run_max_x = first_x
    let mut run_ascent = font_size_vp * 0.8
    let mut run_descent = font_size_vp * 0.2
    while idx < pending.length() &&
          pending[idx].0 == face_id &&
          pending[idx].1 == face_ver {
      let g = pending[idx]
      run.push({ glyph_id: g.2, x: glyph_mat.e + g.3, y: glyph_mat.f, })
      run_min_x = run_min_x.min(g.3)
      run_max_x = run_max_x.max(g.3 + g.4)
      run_ascent = run_ascent.max(g.5)
      run_descent = run_descent.max(g.6)
      idx += 1
    }
    let res_ref = @scene.ResourceRef::new(face_id, face_ver, @scene.FontFace)
    let bounds : @scene.Rect = {
      x: glyph_mat.e + run_min_x,
      y: glyph_mat.f - run_ascent,
      w: (run_max_x - run_min_x).max(0.0),
      h: (run_ascent + run_descent).max(1.0),
    }
    if self.emit_node(
        NODE_TAG_TEXT,
        bounds,
        @scene.Glyphs(
          face_id~,
          face_ver~,
          font_size=font_size_vp,
          color~,
          integer_snap=false,
          glyphs=ReadOnlyArray::from_array(run),
        ),
        resource_refs=[res_ref],
      )
      is Err(e) {
      return Err(e)
    }
  }
  Ok(())
}
