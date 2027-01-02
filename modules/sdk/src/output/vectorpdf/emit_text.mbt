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
) -> Unit raise @base.CoreError {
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
        let raw_gid = slot.font.unicode_to_gid.get(cp).unwrap_or(0U)
        let gid = if raw_gid == 0U {
          self.doc.record_missing_glyph(Some(ch.to_int()))
          if !self.doc.lossy_fallback &&
            self.doc.missing_codepoints.length() >= 8 {
            self.doc.fail_if_strict_missing()
          }
          let q_gid = slot.font.unicode_to_gid.get(0x3FU).unwrap_or(0U)
          if !slot.gid_to_unicode.contains(q_gid) {
            slot.gid_to_unicode[q_gid] = "?"
          }
          q_gid
        } else {
          if !slot.gid_to_unicode.contains(raw_gid) {
            let sb = StringBuilder()
            sb.write_char(ch)
            slot.gid_to_unicode[raw_gid] = sb.to_string()
          }
          raw_gid
        }
        slot.used_gids[gid] = true
        gids.push(gid)
      }
      self.doc.fail_if_strict_missing()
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
    let emit_ch = if winansi_byte(ch.to_int()) is Some(_) {
      ch
    } else {
      self.doc.record_missing_glyph(Some(ch.to_int()))
      if !self.doc.lossy_fallback && self.doc.missing_codepoints.length() >= 8 {
        self.doc.fail_if_strict_missing()
      }
      '?'
    }
    let (fname, fobj_id, code) = self.doc.encode_char(
      face_id, base_font, emit_ch,
    )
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
  self.doc.fail_if_strict_missing()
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
  if glyph_id == 0U {
    return None
  }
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
    Some(sfnt) =>
      match sfnt.gid_to_unicode.get(glyph_id) {
        Some(s) => return Some(s)
        None => ()
      }
    None => ()
  }
  match self.font_env {
    Some(env) =>
      match env.get_face(face_id) {
        Some(face) if face.covers_unmapped =>
          if glyph_id >= face.glyph_id_salt {
            if face.glyph_count() > 0 &&
              glyph_id >= face.glyph_id_salt + 1U &&
              glyph_id <= face.glyph_id_salt + 0x5FU {
              let ascii_cp = glyph_id - face.glyph_id_salt + 0x1FU
              match face.glyph_metrics(ascii_cp) {
                Some(gm) if gm.glyph_id == glyph_id =>
                  return codepoint_to_string(ascii_cp)
                _ => ()
              }
            }
            let cp = glyph_id - face.glyph_id_salt
            if cp > 0U && cp <= 0x10FFFFU && !(cp >= 0xD800U && cp <= 0xDFFFU) {
              match face.glyph_metrics(cp) {
                Some(gm) if gm.glyph_id == glyph_id =>
                  return codepoint_to_string(cp)
                _ => ()
              }
            }
          }
        _ => ()
      }
    None => ()
  }
  None
}

///|
fn PageEmitter::emit_glyphs(
  self : PageEmitter,
  face_id : UInt64,
  font_size : Double,
  color : @scene.Rgba8,
  glyphs : ReadOnlyArray[@scene.GlyphPos],
) -> Unit raise @base.CoreError {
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
      let mut prev_x = glyphs[0].x
      let mut prev_adv = font_size
      let mut has_prev = false
      for g in glyphs {
        let split = has_prev &&
          (
            (g.y - run_y).abs() > 0.1 ||
            g.x < prev_x - 0.1 ||
            g.x - prev_x > prev_adv.max(font_size) * 1.5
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
        let emit_gid = match
          self.resolve_glyph_unicode_opt(face_id, g.glyph_id) {
          Some(uni) if g.glyph_id != 0U => {
            if !slot.gid_to_unicode.contains(g.glyph_id) {
              slot.gid_to_unicode[g.glyph_id] = uni
            }
            g.glyph_id
          }
          _ => {
            self.doc.record_missing_glyph(None)
            if !self.doc.lossy_fallback && self.doc.substituted_glyph_count >= 8 {
              self.doc.fail_if_strict_missing()
            }
            let q_gid = slot.font.unicode_to_gid.get(0x3FU).unwrap_or(0U)
            if !slot.gid_to_unicode.contains(q_gid) {
              slot.gid_to_unicode[q_gid] = "?"
            }
            q_gid
          }
        }
        slot.used_gids[emit_gid] = true
        run_gids.push(emit_gid)
        prev_x = g.x
        prev_adv = slot.font.advance_units(emit_gid).to_double() * scale
        has_prev = true
      }
      self.doc.fail_if_strict_missing()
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
    let uni_opt = self.resolve_glyph_unicode_opt(face_id, g.glyph_id)
    match uni_opt {
      Some(uni) if !uni.is_empty() =>
        for ch in uni {
          let emit_ch = if winansi_byte(ch.to_int()) is Some(_) {
            ch
          } else {
            self.doc.record_missing_glyph(Some(ch.to_int()))
            if !self.doc.lossy_fallback &&
              self.doc.missing_codepoints.length() >= 8 {
              self.doc.fail_if_strict_missing()
            }
            '?'
          }
          let (fname, fobj_id, code) = self.doc.encode_char(
            face_id, base_font, emit_ch,
          )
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
      _ => {
        self.doc.record_missing_glyph(None)
        if !self.doc.lossy_fallback && self.doc.substituted_glyph_count >= 8 {
          self.doc.fail_if_strict_missing()
        }
        let (fname, fobj_id, code) = self.doc.encode_char(
          face_id, base_font, '?',
        )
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
    }
    prev_x = g.x
    has_prev = true
  }
  self.doc.fail_if_strict_missing()
  self.flush_text_segment(active_font, font_size, run_x, run_y, active_codes)
  if gs {
    self.sb.write_string("Q\n")
  }
}
