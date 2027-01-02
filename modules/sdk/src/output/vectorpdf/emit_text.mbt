///|
/// PDF 1.7 standard-font selection and selectable text operator emitters for
/// WOSC `Glyphs` and explicit `VectorTextRun` entries.

///|
fn pick_base_font(font_env : @fonts.LayoutFontEnv?, face_id : UInt64) -> String {
  match font_env {
    None => "Helvetica"
    Some(env) =>
      match env.get_face(face_id) {
        None => "Helvetica"
        Some(face) => {
          let fam = face.family.to_lower()
          let bold = face.weight >= 600
          let italic = face.italic
          if fam.contains("courier") ||
            fam.contains("mono") ||
            fam.contains("consol") {
            match (bold, italic) {
              (true, true) => "Courier-BoldOblique"
              (true, false) => "Courier-Bold"
              (false, true) => "Courier-Oblique"
              (false, false) => "Courier"
            }
          } else if (
              fam.contains("times") ||
              fam.contains("serif") ||
              fam.contains("georgia")
            ) &&
            !fam.contains("sans") {
            match (bold, italic) {
              (true, true) => "Times-BoldItalic"
              (true, false) => "Times-Bold"
              (false, true) => "Times-Italic"
              (false, false) => "Times-Roman"
            }
          } else {
            match (bold, italic) {
              (true, true) => "Helvetica-BoldOblique"
              (true, false) => "Helvetica-Bold"
              (false, true) => "Helvetica-Oblique"
              (false, false) => "Helvetica"
            }
          }
        }
      }
  }
}

///|
fn format_pdf_encoded_codes(codes : Array[Int32]) -> String {
  let mut all_printable = true
  for c in codes {
    if c < 0x20 || c > 0x7E {
      all_printable = false
      break
    }
  }
  let sb = StringBuilder()
  if all_printable {
    sb.write_char('(')
    for c in codes {
      if c == 0x28 {
        sb.write_string("\\(")
      } else if c == 0x29 {
        sb.write_string("\\)")
      } else if c == 0x5C {
        sb.write_string("\\\\")
      } else {
        sb.write_char(c.unsafe_to_char())
      }
    }
    sb.write_char(')')
  } else {
    sb.write_char('<')
    for c in codes {
      push_hex_u8(sb, c)
    }
    sb.write_char('>')
  }
  sb.to_string()
}

///|
fn PageEmitter::flush_text_segment(
  self : PageEmitter,
  font_name : String,
  font_size : Double,
  x : Double,
  y : Double,
  codes : Array[Int32],
) -> Unit {
  if codes.is_empty() {
    return
  }
  // Flip glyph Y locally inside the page's y-down CTM so text renders upright.
  self.sb.write_string(
    "BT\n/\{font_name} \{fmt_num(font_size)} Tf\n1 0 0 -1 \{fmt_num(x)} \{fmt_num(y)} Tm\n\{format_pdf_encoded_codes(codes)} Tj\nET\n",
  )
  self.text_draw_ops += 1
}

///|
fn PageEmitter::flush_cid_text_segment(
  self : PageEmitter,
  font_name : String,
  font_size : Double,
  x : Double,
  y : Double,
  gids : Array[UInt32],
) -> Unit {
  if gids.is_empty() {
    return
  }
  let sb = StringBuilder()
  sb.write_char('<')
  for gid in gids {
    push_hex_u16(sb, gid)
  }
  sb.write_char('>')
  self.sb.write_string(
    "BT\n/\{font_name} \{fmt_num(font_size)} Tf\n1 0 0 -1 \{fmt_num(x)} \{fmt_num(y)} Tm\n\{sb.to_string()} Tj\nET\n",
  )
  self.text_draw_ops += 1
}

///|
fn PageEmitter::emit_unicode_text(
  self : PageEmitter,
  face_id : UInt64,
  font_size : Double,
  x : Double,
  y : Double,
  text : String,
  color : @scene.Rgba8,
) -> Unit {
  if text.is_empty() || font_size <= 0.0 {
    return
  }
  match self.doc.get_or_create_embedded_font(face_id) {
    Some(slot) => {
      let gs = self.emit_fill_color_scope(color)
      self.used_fonts[slot.res_name] = slot.obj_id
      let gids : Array[UInt32] = []
      for ch in text {
        let cp = ch.to_int().reinterpret_as_uint()
        let gid = slot.font.unicode_to_gid.get(cp).unwrap_or(0U)
        slot.used_gids[gid] = true
        if gid != 0U && !slot.gid_to_unicode.contains(gid) {
          let sb = StringBuilder()
          sb.write_char(ch)
          slot.gid_to_unicode[gid] = sb.to_string()
        }
        gids.push(gid)
      }
      self.flush_cid_text_segment(slot.res_name, font_size, x, y, gids)
      if gs {
        self.sb.write_string("Q\n")
      }
      return
    }
    None => ()
  }
  let base_font = pick_base_font(self.font_env, face_id)
  let gs = self.emit_fill_color_scope(color)
  let mut active_font = ""
  let mut active_codes : Array[Int32] = []
  let mut active_x = x
  let mut cursor_x = x
  for ch in text {
    let (fname, fobj_id, code) = self.doc.encode_char(face_id, base_font, ch)
    self.used_fonts[fname] = fobj_id
    if active_font != fname {
      self.flush_text_segment(active_font, font_size, active_x, y, active_codes)
      active_font = fname
      active_codes = []
      active_x = cursor_x
    }
    active_codes.push(code)
    cursor_x += font_size * 0.55
  }
  self.flush_text_segment(active_font, font_size, active_x, y, active_codes)
  if gs {
    self.sb.write_string("Q\n")
  }
}

///|
fn PageEmitter::resolve_glyph_unicode_opt(
  self : PageEmitter,
  face_id : UInt64,
  glyph_id : UInt32,
) -> String? {
  match self.glyph_unicode {
    Some(by_face) =>
      match by_face.get(face_id) {
        Some(table) =>
          match table.get(glyph_id) {
            Some(s) => return Some(s)
            None => ()
          }
        None => ()
      }
    None => ()
  }
  match self.doc.font_programs.get(face_id) {
    Some(sfnt) => sfnt.gid_to_unicode.get(glyph_id)
    None => None
  }
}

///|
fn PageEmitter::resolve_glyph_unicode(
  self : PageEmitter,
  face_id : UInt64,
  glyph_id : UInt32,
) -> String {
  match self.resolve_glyph_unicode_opt(face_id, glyph_id) {
    Some(s) => s
    None =>
      if glyph_id >= 32U && glyph_id <= 126U {
        let sb = StringBuilder()
        sb.write_char(glyph_id.reinterpret_as_int().unsafe_to_char())
        sb.to_string()
      } else {
        "?"
      }
  }
}

///|
fn PageEmitter::emit_glyphs(
  self : PageEmitter,
  face_id : UInt64,
  font_size : Double,
  color : @scene.Rgba8,
  glyphs : ReadOnlyArray[@scene.GlyphPos],
) -> Unit {
  if glyphs.is_empty() || font_size <= 0.0 {
    return
  }
  match self.doc.get_or_create_embedded_font(face_id) {
    Some(slot) => {
      let gs = self.emit_fill_color_scope(color)
      self.used_fonts[slot.res_name] = slot.obj_id
      let scale = font_size / slot.font.units_per_em.to_double()
      let mut run_gids : Array[UInt32] = []
      let mut run_x = glyphs[0].x
      let mut run_y = glyphs[0].y
      let mut expected_x = glyphs[0].x
      let mut has_prev = false
      for g in glyphs {
        let split = has_prev &&
          (
            (g.y - run_y).abs() > 0.1 ||
            g.x < expected_x - 0.5 ||
            g.x > expected_x + 0.5
          )
        if split {
          self.flush_cid_text_segment(
            slot.res_name,
            font_size,
            run_x,
            run_y,
            run_gids,
          )
          run_gids = []
          run_x = g.x
          run_y = g.y
        }
        slot.used_gids[g.glyph_id] = true
        if !slot.gid_to_unicode.contains(g.glyph_id) {
          match self.resolve_glyph_unicode_opt(face_id, g.glyph_id) {
            Some(uni) => slot.gid_to_unicode[g.glyph_id] = uni
            None => ()
          }
        }
        run_gids.push(g.glyph_id)
        expected_x = g.x +
          slot.font.advance_units(g.glyph_id).to_double() * scale
        has_prev = true
      }
      self.flush_cid_text_segment(
        slot.res_name,
        font_size,
        run_x,
        run_y,
        run_gids,
      )
      if gs {
        self.sb.write_string("Q\n")
      }
      return
    }
    None => ()
  }
  let base_font = pick_base_font(self.font_env, face_id)
  let gs = self.emit_fill_color_scope(color)
  let mut active_font = ""
  let mut active_codes : Array[Int32] = []
  let mut run_x = glyphs[0].x
  let mut run_y = glyphs[0].y
  let mut prev_x = glyphs[0].x
  let mut has_prev = false
  for g in glyphs {
    let uni = self.resolve_glyph_unicode(face_id, g.glyph_id)
    let gap_split = has_prev &&
      (
        (g.y - run_y).abs() > 0.1 ||
        g.x < prev_x - 0.1 ||
        g.x - prev_x > font_size * 1.5
      )
    if gap_split {
      self.flush_text_segment(
        active_font, font_size, run_x, run_y, active_codes,
      )
      active_codes = []
      run_x = g.x
      run_y = g.y
    }
    for ch in uni {
      let (fname, fobj_id, code) = self.doc.encode_char(face_id, base_font, ch)
      self.used_fonts[fname] = fobj_id
      if active_font != "" && active_font != fname {
        self.flush_text_segment(
          active_font, font_size, run_x, run_y, active_codes,
        )
        active_codes = []
        run_x = g.x
        run_y = g.y
      }
      active_font = fname
      active_codes.push(code)
    }
    prev_x = g.x
    has_prev = true
  }
  self.flush_text_segment(active_font, font_size, run_x, run_y, active_codes)
  if gs {
    self.sb.write_string("Q\n")
  }
}
