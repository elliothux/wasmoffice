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
