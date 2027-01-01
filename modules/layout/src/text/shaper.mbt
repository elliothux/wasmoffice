///|
priv struct LogicalGlyph {
  codepoint : UInt32
  cluster : Int32
  utf16_len : Int32
  face_id : UInt64
  face_version : UInt64
  glyph_id : UInt32
  advance : Double
  ascent : Double
  descent : Double
  line_gap : Double
  is_missing : Bool
  is_tab : Bool
}

///|
fn is_cjk_char(cp : UInt32) -> Bool {
  classify_script(cp) == Cjk
}

///|
fn is_katakana_letter(cp : UInt32) -> Bool {
  cp >= 0x30A1U && cp <= 0x30FAU
}

///|
fn is_cjk_no_break_before(cp : UInt32) -> Bool {
  cp == 0x3001U || // 、
  cp == 0x3002U || // 。
  cp == 0xFF0CU || // ，
  cp == 0xFF0EU || // ．
  cp == 0xFF01U || // ！
  cp == 0xFF1FU || // ？
  cp == 0xFF1AU || // ：
  cp == 0xFF1BU || // ；
  cp == 0xFF09U || // ）
  cp == 0x3011U || // 】
  cp == 0x300DU || // 」
  cp == 0x300FU || // 』
  cp == 0x300BU || // 》
  cp == 0x3015U || // 〕
  cp == 0x3009U || // 〉
  cp == 0x30FCU // ー
}

///|
fn is_cjk_no_break_after(cp : UInt32) -> Bool {
  cp == 0xFF08U || // （
  cp == 0x3010U || // 【
  cp == 0x300CU || // 「
  cp == 0x300EU || // 『
  cp == 0x300AU || // 《
  cp == 0x3014U || // 〔
  cp == 0x3008U // 〈
}

///|
fn is_small_kana(cp : UInt32) -> Bool {
  cp == 0x3041U ||
  cp == 0x3043U ||
  cp == 0x3045U ||
  cp == 0x3047U ||
  cp == 0x3049U ||
  cp == 0x3063U ||
  cp == 0x3083U ||
  cp == 0x3085U ||
  cp == 0x3087U ||
  cp == 0x308EU ||
  cp == 0x30A1U ||
  cp == 0x30A3U ||
  cp == 0x30A5U ||
  cp == 0x30A7U ||
  cp == 0x30A9U ||
  cp == 0x30C3U ||
  cp == 0x30E3U ||
  cp == 0x30E5U ||
  cp == 0x30E7U ||
  cp == 0x30EEU
}

///|
fn lang_primary_tag(language : String) -> String {
  let lower = language.trim().to_lower()
  match lower.find("-") {
    Some(idx) => lower[:idx].to_owned()
    None => lower.to_owned()
  }
}

///|
fn is_french_attached_punct(cp : UInt32) -> Bool {
  cp == 0x003AU || cp == 0x003BU || cp == 0x0021U || cp == 0x003FU
}

///|
/// Determines whether a soft line break is allowed between `prev_cp` and `next_cp`.
fn can_break_between(
  prev_cp : UInt32,
  next_cp : UInt32,
  lang_tag : String,
) -> Bool {
  if prev_cp == 0x00A0U || next_cp == 0x00A0U || next_cp == 0x202FU {
    return false
  }
  if lang_tag == "fr" && is_french_attached_punct(next_cp) {
    return false
  }
  if is_cjk_no_break_before(next_cp) || is_cjk_no_break_after(prev_cp) {
    return false
  }
  if lang_tag == "ja" {
    if is_small_kana(next_cp) {
      return false
    }
    if is_katakana_letter(prev_cp) && is_katakana_letter(next_cp) {
      return false
    }
  }
  if prev_cp == 0x0020U || prev_cp == 0x0009U {
    return true
  }
  if prev_cp == 0x002DU || prev_cp == 0x2010U || prev_cp == 0x00ADU {
    return lang_tag != "und"
  }
  if prev_cp == 0x002FU {
    return lang_tag != "de"
  }
  is_cjk_char(prev_cp) || is_cjk_char(next_cp)
}

///|
fn default_line_metrics(
  style : TextStyle,
  env : @fonts.LayoutFontEnv,
) -> (Double, Double, Double) {
  let pref : String? = if style.font_family.is_empty() {
    None
  } else {
    Some(style.font_family)
  }
  match
    env.primary_face_metrics(
      preferred_family?=pref,
      weight=style.weight,
      italic=style.italic,
    ) {
    Some(face) => {
      let scale = style.font_size_pt / face.units_per_em.to_double()
      (
        face.ascent.to_double() * scale,
        face.descent.to_double() * scale,
        face.line_gap.to_double() * scale,
      )
    }
    None => (style.font_size_pt * 0.8, style.font_size_pt * 0.2, 0.0)
  }
}

///|
fn tab_advance(cur_x : Double, tab_stop_pt : Double) -> Double {
  let stop = if tab_stop_pt > 0.0 { tab_stop_pt } else { 36.0 }
  let step = (cur_x / stop + 1.0e-9).floor() + 1.0
  let next_x = step * stop
  let adv = next_x - cur_x
  if adv <= 1.0e-9 {
    stop
  } else {
    adv
  }
}

///|
fn finalize_line(
  items : ArrayView[LogicalGlyph],
  start_utf16 : Int32,
  end_utf16 : Int32,
  line_origin_x : Double,
  baseline_top_y : Double,
  style : TextStyle,
  env : @fonts.LayoutFontEnv,
) -> ShapedLine {
  let (def_asc, def_desc, def_gap) = default_line_metrics(style, env)
  if items.is_empty() {
    let height = (def_asc + def_desc + def_gap) * style.line_height_mult
    return {
      start_utf16,
      end_utf16,
      width: 0.0,
      ascent: def_asc,
      descent: def_desc,
      height,
      glyphs: [],
      bidi_levels: [],
      glyph_utf16_lens: [],
    }
  }
  let len = items.length()
  let mut max_asc = 0.0
  let mut max_desc = 0.0
  let mut max_gap = 0.0
  let cps : Array[UInt32] = Array::make(len, 0U)
  for i in 0..<len {
    let g = items[i]
    cps[i] = g.codepoint
    if g.ascent > max_asc {
      max_asc = g.ascent
    }
    if g.descent > max_desc {
      max_desc = g.descent
    }
    if g.line_gap > max_gap {
      max_gap = g.line_gap
    }
  }
  if max_asc == 0.0 && max_desc == 0.0 {
    max_asc = def_asc
    max_desc = def_desc
    max_gap = def_gap
  }
  let levels = resolve_bidi_levels(cps[:], style.base_direction)
  apply_bidi_l1(cps[:], levels, style.base_direction)
  let visual_idx = visual_order_indices(levels[:])
  let glyphs : Array[PositionedGlyph] = []
  let out_levels : Array[Int32] = []
  let out_lens : Array[Int32] = []
  let baseline_y = baseline_top_y + max_asc
  let mut x = line_origin_x
  let mut total_width = 0.0
  for vi in visual_idx {
    let g = items[vi]
    let adv = if g.is_tab {
      tab_advance(x, style.tab_stop_pt)
    } else {
      g.advance
    }
    glyphs.push({
      face_id: g.face_id,
      face_version: g.face_version,
      glyph_id: g.glyph_id,
      cluster: g.cluster,
      x,
      y: baseline_y,
      advance: adv,
      is_missing: g.is_missing,
    })
    out_levels.push(levels[vi])
    out_lens.push(g.utf16_len)
    x += adv
    total_width += adv
  }
  let height = (max_asc + max_desc + max_gap) * style.line_height_mult
  {
    start_utf16,
    end_utf16,
    width: total_width,
    ascent: max_asc,
    descent: max_desc,
    height,
    glyphs: ReadOnlyArray::from_array(glyphs),
    bidi_levels: ReadOnlyArray::from_array(out_levels),
    glyph_utf16_lens: ReadOnlyArray::from_array(out_lens),
  }
}

///|
fn validate_shape_inputs(
  style : TextStyle,
  available_width : Double,
  first_line_indent : Double,
) -> Unit raise @base.CoreError {
  if style.font_size_pt.is_nan() ||
    style.font_size_pt.is_inf() ||
    style.font_size_pt <= 0.0 {
    raise @base.InvalidTarget(
      reason="layout-invalid-font-size: font_size_pt must be finite and > 0",
    )
  }
  if style.line_height_mult.is_nan() ||
    style.line_height_mult.is_inf() ||
    style.line_height_mult <= 0.0 {
    raise @base.InvalidTarget(
      reason="layout-invalid-line-height: line_height_mult must be finite and > 0",
    )
  }
  if available_width.is_nan() || available_width < 0.0 {
    raise @base.InvalidTarget(
      reason="layout-invalid-width: available_width must be non-negative",
    )
  }
  if style.tab_stop_pt.is_nan() ||
    style.tab_stop_pt.is_inf() ||
    style.tab_stop_pt < 0.0 {
    raise @base.InvalidTarget(
      reason="layout-invalid-tab-stop: tab_stop_pt must be finite and >= 0",
    )
  }
  if first_line_indent.is_nan() || first_line_indent.is_inf() {
    raise @base.InvalidTarget(
      reason="layout-invalid-indent: first_line_indent must be finite",
    )
  }
}

///|
fn push_unique_face(
  used_faces : Array[@fonts.FontFaceRef],
  seen : Map[@fonts.FontFaceRef, Bool],
  face_ref : @fonts.FontFaceRef,
) -> Unit {
  if !seen.contains(face_ref) {
    seen[face_ref] = true
    used_faces.push(face_ref)
  }
}

///|
fn push_unique_cp(
  missed : Array[UInt32],
  seen : Map[UInt32, Bool],
  cp : UInt32,
) -> Unit {
  if !seen.contains(cp) {
    seen[cp] = true
    missed.push(cp)
  }
}

///|
fn shape_hard_segment(
  segment : ArrayView[LogicalGlyph],
  seg_start_utf16 : Int32,
  seg_end_utf16 : Int32,
  available_width : Double,
  first_line_indent : Double,
  lang_tag : String,
  style : TextStyle,
  env : @fonts.LayoutFontEnv,
  lines : Array[ShapedLine],
  cur_y : Double,
) -> Double {
  let mut y = cur_y
  if segment.is_empty() {
    let origin = if lines.is_empty() { first_line_indent } else { 0.0 }
    let line = finalize_line(
      segment, seg_start_utf16, seg_end_utf16, origin, y, style, env,
    )
    lines.push(line)
    return y + line.height
  }
  let n = segment.length()
  let mut start = 0
  while start < n {
    let line_origin = if lines.is_empty() { first_line_indent } else { 0.0 }
    let line_limit = if available_width.is_inf() {
      available_width
    } else if available_width > line_origin {
      available_width - line_origin
    } else {
      0.0
    }
    let mut x = line_origin
    let mut rel_w = 0.0
    let mut last_break_end : Int32? = None
    let mut end = start
    while end < n {
      let g = segment[end]
      let adv = if g.is_tab {
        tab_advance(x, style.tab_stop_pt)
      } else {
        g.advance
      }
      if end > start && rel_w + adv > line_limit + 1.0e-9 {
        break
      }
      x += adv
      rel_w += adv
      end += 1
      if end < n &&
        can_break_between(g.codepoint, segment[end].codepoint, lang_tag) {
        last_break_end = Some(end)
      }
    }
    let cut = if end < n {
      match last_break_end {
        Some(b) if b > start => b
        _ => if end > start { end } else { start + 1 }
      }
    } else {
      end
    }
    let line_start = segment[start].cluster
    let last_g = segment[cut - 1]
    let line_end = last_g.cluster + last_g.utf16_len
    let line = finalize_line(
      segment[start:cut],
      line_start,
      line_end,
      line_origin,
      y,
      style,
      env,
    )
    lines.push(line)
    y += line.height
    start = cut
  }
  y
}

///|
/// Shapes and wraps one paragraph deterministically against `env`.
/// Records exact deduplicated `used_faces` and `missed_codepoints` for cache invalidation.
pub fn shape_and_break_paragraph(
  text : String,
  style : TextStyle,
  available_width : Double,
  env : @fonts.LayoutFontEnv,
  first_line_indent~ : Double = 0.0,
) -> ShapedParagraph raise @base.CoreError {
  validate_shape_inputs(style, available_width, first_line_indent)
  let chars = decode_utf16_chars(text)
  let pref_family : String? = if style.font_family.is_empty() {
    None
  } else {
    Some(style.font_family)
  }
  let (def_asc, def_desc, def_gap) = default_line_metrics(style, env)
  let lang_tag = lang_primary_tag(env.language)
  let used_faces : Array[@fonts.FontFaceRef] = []
  let seen_faces : Map[@fonts.FontFaceRef, Bool] = Map([])
  let missed_cps : Array[UInt32] = []
  let seen_missed : Map[UInt32, Bool] = Map([])
  let lines : Array[ShapedLine] = []
  let mut segment : Array[LogicalGlyph] = []
  let mut seg_start_utf16 = 0
  let mut cur_y = 0.0
  let mut i = 0
  while i < chars.length() {
    let ch = chars[i]
    let cp = ch.codepoint
    if cp == 0x000AU || cp == 0x000DU {
      cur_y = shape_hard_segment(
        segment[:],
        seg_start_utf16,
        ch.utf16_offset,
        available_width,
        first_line_indent,
        lang_tag,
        style,
        env,
        lines,
        cur_y,
      )
      segment = []
      if cp == 0x000DU &&
        i + 1 < chars.length() &&
        chars[i + 1].codepoint == 0x000AU {
        i += 1
        seg_start_utf16 = chars[i].utf16_offset + chars[i].utf16_len
      } else {
        seg_start_utf16 = ch.utf16_offset + ch.utf16_len
      }
      i += 1
      continue
    }
    if cp == 0x0009U {
      segment.push({
        codepoint: cp,
        cluster: ch.utf16_offset,
        utf16_len: ch.utf16_len,
        face_id: 0UL,
        face_version: 0UL,
        glyph_id: 0U,
        advance: 0.0,
        ascent: def_asc,
        descent: def_desc,
        line_gap: def_gap,
        is_missing: false,
        is_tab: true,
      })
      i += 1
      continue
    }
    let resolved = env.resolve_glyph(
      cp,
      preferred_family?=pref_family,
      weight=style.weight,
      italic=style.italic,
    )
    if resolved.is_missing {
      push_unique_cp(missed_cps, seen_missed, cp)
    } else {
      push_unique_face(used_faces, seen_faces, {
        face_id: resolved.face_id,
        version: resolved.face_version,
      })
    }
    let scale = style.font_size_pt / resolved.units_per_em.to_double()
    let adv = resolved.advance_units.to_double() * scale +
      style.letter_spacing_pt
    segment.push({
      codepoint: cp,
      cluster: ch.utf16_offset,
      utf16_len: ch.utf16_len,
      face_id: resolved.face_id,
      face_version: resolved.face_version,
      glyph_id: resolved.glyph_id,
      advance: adv,
      ascent: resolved.ascent.to_double() * scale,
      descent: resolved.descent.to_double() * scale,
      line_gap: resolved.line_gap.to_double() * scale,
      is_missing: resolved.is_missing,
      is_tab: false,
    })
    i += 1
  }
  cur_y = shape_hard_segment(
    segment[:],
    seg_start_utf16,
    text.length(),
    available_width,
    first_line_indent,
    lang_tag,
    style,
    env,
    lines,
    cur_y,
  )
  let mut max_line_width = 0.0
  for line in lines {
    if line.width > max_line_width {
      max_line_width = line.width
    }
  }
  {
    lines: ReadOnlyArray::from_array(lines),
    total_height: cur_y,
    max_line_width,
    used_faces: ReadOnlyArray::from_array(used_faces),
    missed_codepoints: ReadOnlyArray::from_array(missed_cps),
    language: env.language,
    compat_mode: env.compat_mode,
    shaping_flags: env.shaping_flags,
  }
}
