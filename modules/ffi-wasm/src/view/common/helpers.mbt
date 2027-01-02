///|
/// Shared viewport, overlay, and font-environment JSON helpers for isolated view foreign libraries.
/// Zero format, OOXML, PDF, or SDK imports.

///|
pub fn parse_viewport(
  obj : Map[String, Json],
) -> Result[@scene.ViewportSpec, String] {
  match obj.get("viewport") {
    Some(Object(vp)) => {
      let scroll_x = match vp.get("scrollX") {
        Some(Number(n, ..)) => n
        None | Some(Null) => 0.0
        Some(_) => return Err("viewport.scrollX must be a number")
      }
      let scroll_y = match vp.get("scrollY") {
        Some(Number(n, ..)) => n
        None | Some(Null) => 0.0
        Some(_) => return Err("viewport.scrollY must be a number")
      }
      let width = match @wire_common.require_double(vp, "width") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let height = match @wire_common.require_double(vp, "height") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let zoom = match vp.get("zoom") {
        Some(Number(n, ..)) => n
        None | Some(Null) => 1.0
        Some(_) => return Err("viewport.zoom must be a number")
      }
      let prefetch_margin = match vp.get("prefetchMargin") {
        Some(Number(n, ..)) => n
        None | Some(Null) => 0.0
        Some(_) => return Err("viewport.prefetchMargin must be a number")
      }
      let spec : @scene.ViewportSpec = {
        scroll_x,
        scroll_y,
        width,
        height,
        zoom,
        prefetch_margin,
      }
      if !spec.is_valid() {
        return Err("viewport dimensions and zoom must be finite and positive")
      }
      Ok(spec)
    }
    Some(_) => Err("field 'viewport' must be an object")
    None => Err("missing required object field 'viewport'")
  }
}

///|
fn parse_rgba8(obj : Map[String, Json]) -> Result[@scene.Rgba8, String] {
  let r = match @wire_common.require_int32(obj, "r") {
    Ok(v) if v >= 0 && v <= 255 => v.to_byte()
    Ok(_) => return Err("overlay color r must be in 0..255")
    Err(msg) => return Err(msg)
  }
  let g = match @wire_common.require_int32(obj, "g") {
    Ok(v) if v >= 0 && v <= 255 => v.to_byte()
    Ok(_) => return Err("overlay color g must be in 0..255")
    Err(msg) => return Err(msg)
  }
  let b = match @wire_common.require_int32(obj, "b") {
    Ok(v) if v >= 0 && v <= 255 => v.to_byte()
    Ok(_) => return Err("overlay color b must be in 0..255")
    Err(msg) => return Err(msg)
  }
  let a = match @wire_common.opt_int32(obj, "a") {
    Ok(Some(v)) if v >= 0 && v <= 255 => v.to_byte()
    Ok(None) => b'\xff'
    Ok(_) => return Err("overlay color a must be in 0..255")
    Err(msg) => return Err(msg)
  }
  Ok(@scene.Rgba8::new(r, g, b, a))
}

///|
pub fn parse_overlays(
  obj : Map[String, Json],
) -> Result[ReadOnlyArray[@scene.OverlayItem], String] {
  match obj.get("overlays") {
    None | Some(Null) => Ok(ReadOnlyArray::from_array([]))
    Some(Array(items)) => {
      let out : Array[@scene.OverlayItem] = []
      for item in items {
        guard item is Object(o) else {
          return Err("overlay entry must be an object")
        }
        let kind_str = match @wire_common.require_string(o, "kind") {
          Ok(s) => s
          Err(msg) => return Err(msg)
        }
        let kind : @scene.OverlayKind = if kind_str == "caret" {
          Caret
        } else if kind_str == "selection" {
          Selection
        } else if kind_str == "dragGuide" {
          DragGuide
        } else {
          return Err("unknown overlay kind: '\{kind_str}'")
        }
        let x = match @wire_common.require_double(o, "x") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let y = match @wire_common.require_double(o, "y") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let w = match @wire_common.require_double(o, "w") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let h = match @wire_common.require_double(o, "h") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let color = match o.get("color") {
          Some(Object(c)) =>
            match parse_rgba8(c) {
              Ok(rgba) => rgba
              Err(msg) => return Err(msg)
            }
          None | Some(Null) =>
            @scene.Rgba8::new(b'\x1a', b'\x73', b'\xe8', b'\x80')
          Some(_) => return Err("overlay color must be an object")
        }
        out.push({ kind, x, y, w, h, color, })
      }
      Ok(ReadOnlyArray::from_array(out))
    }
    Some(_) => Err("field 'overlays' must be an array")
  }
}

///|
pub fn parse_font_env(
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> Result[@fonts.LayoutFontEnv, String] {
  let primary = match @wire_common.opt_string(obj, "primaryFontFamily") {
    Ok(Some(s)) if !s.is_empty() => s
    Ok(_) => "Noto Sans"
    Err(msg) => return Err(msg)
  }
  let faces : Array[@fonts.FontFaceMetrics] = []
  match obj.get("fonts") {
    None | Some(Null) =>
      faces.push(
        @fonts.FontFaceMetrics::new(
          face_id=1UL,
          version=1UL,
          family=primary,
          weight=400,
          italic=false,
          units_per_em=1000,
          ascent=800,
          descent=200,
          line_gap=0,
          languages=["en"],
          glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 500, glyph_id_base=1U),
          default_advance_units=Some(500),
          covers_unmapped=true,
          glyph_id_salt=0U,
        ),
      )
    Some(Array(items)) =>
      for item in items {
        guard item is Object(f) else {
          return Err("fonts entry must be an object")
        }
        let face_id = match @wire_common.require_uint64(f, "faceId") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let version = match @wire_common.opt_uint64(f, "version") {
          Ok(Some(v)) => v
          Ok(None) => 1UL
          Err(msg) => return Err(msg)
        }
        let family = match @wire_common.require_string(f, "family") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let weight = match @wire_common.opt_int32(f, "weight") {
          Ok(Some(v)) => v
          Ok(None) => 400
          Err(msg) => return Err(msg)
        }
        let italic = match @wire_common.opt_bool(f, "italic") {
          Ok(Some(v)) => v
          Ok(None) => false
          Err(msg) => return Err(msg)
        }
        let face_index = match @wire_common.opt_int32(f, "faceIndex") {
          Ok(Some(v)) => v
          Ok(None) => 0
          Err(msg) => return Err(msg)
        }
        match @wire_common.opt_int32(f, "sfntSlot") {
          Err(msg) => return Err(msg)
          Ok(Some(slot)) => {
            guard inputs.get(slot) is Some(bytes) else {
              return Err("missing SFNT font input at slot \{slot}")
            }
            let metrics = @fonts.FontFaceMetrics::from_sfnt(
              bytes[:],
              face_index~,
              face_id~,
              version~,
              family_override=family,
            ) catch {
              err => return Err(@wire_common.core_error_message(err))
            }
            faces.push(metrics)
          }
          Ok(None) =>
            faces.push(
              @fonts.FontFaceMetrics::new(
                face_id~,
                version~,
                family~,
                weight~,
                italic~,
                units_per_em=1000,
                ascent=800,
                descent=200,
                line_gap=0,
                languages=["en"],
                glyph_map=@fonts.glyph_range_map(
                  0x20U,
                  0x7EU,
                  500,
                  glyph_id_base=1U,
                ),
                default_advance_units=Some(500),
                covers_unmapped=true,
                glyph_id_salt=0U,
              ),
            )
        }
      }
    Some(_) => return Err("field 'fonts' must be an array")
  }
  Ok(
    @fonts.LayoutFontEnv::new(
      primary_family=primary,
      faces=ReadOnlyArray::from_array(faces),
    ),
  )
}

///|
pub fn default_text_style(family : String) -> @text.TextStyle {
  {
    font_family: family,
    font_size_pt: 12.0,
    weight: 400,
    italic: false,
    line_height_mult: 1.2,
    letter_spacing_pt: 0.0,
    tab_stop_pt: 36.0,
    base_direction: @text.Ltr,
  }
}

///|
pub fn parse_hit_test_point(
  obj : Map[String, Json],
) -> Result[(Double, Double), String] {
  let x = match @wire_common.require_double(obj, "x") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let y = match @wire_common.require_double(obj, "y") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  match obj.get("viewport") {
    Some(_) =>
      match parse_viewport(obj) {
        Ok(vp) => Ok((vp.scroll_x + x / vp.zoom, vp.scroll_y + y / vp.zoom))
        Err(msg) => Err(msg)
      }
    None => Ok((x, y))
  }
}

///|
pub fn parse_opt_viewport(
  obj : Map[String, Json],
) -> Result[@scene.ViewportSpec?, String] {
  match obj.get("viewport") {
    None | Some(Null) => Ok(None)
    Some(_) =>
      match parse_viewport(obj) {
        Ok(vp) => Ok(Some(vp))
        Err(msg) => Err(msg)
      }
  }
}

///|
pub fn parse_opt_selection_range(
  obj : Map[String, Json],
) -> Result[(Int32, Int32), String] {
  let start = match @wire_common.opt_int32(obj, "startUtf16") {
    Err(msg) => return Err(msg)
    Ok(Some(v)) => v
    Ok(None) =>
      match @wire_common.opt_int32(obj, "startOffset") {
        Err(msg) => return Err(msg)
        Ok(Some(v)) => v
        Ok(None) => 0
      }
  }
  let end = match @wire_common.opt_int32(obj, "endUtf16") {
    Err(msg) => return Err(msg)
    Ok(Some(v)) => v
    Ok(None) =>
      match @wire_common.opt_int32(obj, "endOffset") {
        Err(msg) => return Err(msg)
        Ok(Some(v)) => v
        Ok(None) => start
      }
  }
  Ok((start, end))
}

///|
pub fn map_rect_opt(
  rect : @scene.Rect,
  viewport : @scene.ViewportSpec?,
) -> @scene.Rect {
  match viewport {
    Some(vp) => vp.document_to_screen_rect(rect)
    None => rect
  }
}

///|
pub fn rect_to_json(r : @scene.Rect) -> Json {
  Json::object({
    "x": Json::number(r.x),
    "y": Json::number(r.y),
    "w": Json::number(r.w),
    "h": Json::number(r.h),
  })
}

///|
pub(all) struct PositionedShapedLine {
  x : Double
  y : Double
  height : Double
  line : @text.ShapedLine
}

///|
pub fn compute_text_selection_geometry(
  lines : Array[PositionedShapedLine],
  start_utf16 : Int32,
  end_utf16 : Int32,
  fallback_x : Double,
  fallback_y : Double,
  fallback_height : Double,
) -> (@scene.Rect, Array[@scene.Rect]) {
  if lines.is_empty() {
    return (
      { x: fallback_x, y: fallback_y, w: 2.0, h: fallback_height.max(1.0), },
      [],
    )
  }
  let last_idx = lines.length() - 1
  let max_end = lines[last_idx].line.end_utf16
  let s = start_utf16.max(0).min(max_end)
  let e = end_utf16.max(0).min(max_end)
  let mut caret_line = lines[0]
  let mut caret_affinity : @text.CursorAffinity = @text.Leading
  if e < lines[0].line.start_utf16 {
    caret_line = lines[0]
    caret_affinity = @text.Leading
  } else {
    let mut matched = false
    for i in 0..<lines.length() {
      let pl = lines[i]
      let is_last = i == last_idx
      if e >= pl.line.start_utf16 && (e < pl.line.end_utf16 || is_last) {
        caret_line = pl
        caret_affinity = if e >= pl.line.end_utf16 && e > pl.line.start_utf16 {
          @text.Trailing
        } else {
          @text.Leading
        }
        matched = true
        break
      }
      if e >= pl.line.start_utf16 {
        caret_line = pl
        caret_affinity = @text.Trailing
      }
    }
    if !matched {
      caret_affinity = @text.Trailing
    }
  }
  let caret_x = caret_line.x +
    @text.cursor_x(caret_line.line, { offset: e, affinity: caret_affinity, })
  let caret_rect : @scene.Rect = {
    x: caret_x,
    y: caret_line.y,
    w: 2.0,
    h: caret_line.height.max(1.0),
  }
  let highlights : Array[@scene.Rect] = []
  let sel_lo = s.min(e)
  let sel_hi = s.max(e)
  if sel_lo < sel_hi {
    for pl in lines {
      let ov_lo = sel_lo.max(pl.line.start_utf16)
      let ov_hi = sel_hi.min(pl.line.end_utf16)
      if ov_lo >= ov_hi {
        continue
      }
      let glyphs = pl.line.glyphs
      let mut emitted_for_line = false
      let mut run_active = false
      let mut run_x0 = 0.0
      let mut run_x1 = 0.0
      for gi in 0..<glyphs.length() {
        let g = glyphs[gi]
        let glen = if gi < pl.line.glyph_utf16_lens.length() {
          pl.line.glyph_utf16_lens[gi]
        } else {
          1
        }
        let g_end = g.cluster + glen
        if g_end > ov_lo && g.cluster < ov_hi {
          let gx0 = g.x
          let gx1 = g.x + g.advance.max(0.0)
          if !run_active {
            run_active = true
            run_x0 = gx0
            run_x1 = gx1
          } else {
            if gx0 < run_x0 {
              run_x0 = gx0
            }
            if gx1 > run_x1 {
              run_x1 = gx1
            }
          }
        } else if run_active {
          highlights.push({
            x: pl.x + run_x0,
            y: pl.y,
            w: (run_x1 - run_x0).max(1.0),
            h: pl.height.max(1.0),
          })
          emitted_for_line = true
          run_active = false
        }
      }
      if run_active {
        highlights.push({
          x: pl.x + run_x0,
          y: pl.y,
          w: (run_x1 - run_x0).max(1.0),
          h: pl.height.max(1.0),
        })
        emitted_for_line = true
      }
      if !emitted_for_line {
        let x0 = @text.cursor_x(pl.line, {
          offset: ov_lo,
          affinity: @text.Leading,
        })
        let x1 = @text.cursor_x(pl.line, {
          offset: ov_hi,
          affinity: @text.Trailing,
        })
        let lo_x = x0.min(x1)
        let hi_x = x0.max(x1)
        highlights.push({
          x: pl.x + lo_x,
          y: pl.y,
          w: (hi_x - lo_x).max(1.0),
          h: pl.height.max(1.0),
        })
      }
    }
  }
  (caret_rect, highlights)
}

///|
pub fn encode_scene_frame_bytes(
  frame : @scene.SceneFrame,
) -> Result[Bytes, String] {
  @scene.encode_scene_frame(frame)
}

///|
pub fn encode_scene_output(
  outputs : @wire_common.OutputStore,
  frame : @scene.SceneFrame,
) -> Result[(Int32, Int32), String] {
  let bytes = match @scene.encode_scene_frame(frame) {
    Ok(b) => b
    Err(msg) => return Err(msg)
  }
  let slot = outputs.push(bytes)
  Ok((slot, bytes.length()))
}
