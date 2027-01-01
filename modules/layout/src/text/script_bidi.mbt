///|
/// Decodes a UTF-16 MoonBit `String` into scalar values with exact UTF-16 offsets.
pub fn decode_utf16_chars(text : String) -> Array[DecodedChar] {
  let out : Array[DecodedChar] = []
  let len = text.length()
  let mut i = 0
  while i < len {
    let hi = text.code_unit_at(i).to_int()
    if hi >= 0xD800 && hi <= 0xDBFF && i + 1 < len {
      let lo = text.code_unit_at(i + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = 0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00)
        out.push({
          codepoint: cp.reinterpret_as_uint(),
          utf16_offset: i,
          utf16_len: 2,
        })
        i += 2
        continue
      }
    }
    let cp = if hi >= 0xD800 && hi <= 0xDFFF { 0xFFFD } else { hi }
    out.push({
      codepoint: cp.reinterpret_as_uint(),
      utf16_offset: i,
      utf16_len: 1,
    })
    i += 1
  }
  out
}

///|
/// Classifies a Unicode scalar value into the engine's UAX #24 script subset.
pub fn classify_script(cp : UInt32) -> TextScript {
  if (cp >= 0x0300U && cp <= 0x036FU) ||
    (cp >= 0x0610U && cp <= 0x061AU) ||
    (cp >= 0x064BU && cp <= 0x065FU) ||
    cp == 0x0670U ||
    (cp >= 0x06D6U && cp <= 0x06DCU) ||
    (cp >= 0x06DFU && cp <= 0x06E4U) ||
    (cp >= 0x06E7U && cp <= 0x06E8U) ||
    (cp >= 0x06EAU && cp <= 0x06EDU) ||
    (cp >= 0x0591U && cp <= 0x05BDU) ||
    cp == 0x05BFU ||
    (cp >= 0x05C1U && cp <= 0x05C2U) ||
    (cp >= 0x05C4U && cp <= 0x05C5U) ||
    cp == 0x05C7U ||
    cp == 0x200CU ||
    cp == 0x200DU ||
    (cp >= 0xFE00U && cp <= 0xFE0FU) {
    return Inherited
  }
  if (cp >= 0x0041U && cp <= 0x005AU) ||
    (cp >= 0x0061U && cp <= 0x007AU) ||
    (cp >= 0x00C0U && cp <= 0x00D6U) ||
    (cp >= 0x00D8U && cp <= 0x00F6U) ||
    (cp >= 0x00F8U && cp <= 0x024FU) ||
    (cp >= 0x1E00U && cp <= 0x1EFFU) {
    return Latin
  }
  if (cp >= 0x0400U && cp <= 0x052FU) ||
    (cp >= 0x2DE0U && cp <= 0x2DFFU) ||
    (cp >= 0xA640U && cp <= 0xA69FU) {
    return Cyrillic
  }
  if (cp >= 0x0590U && cp <= 0x05FFU) || (cp >= 0xFB1DU && cp <= 0xFB4FU) {
    return Hebrew
  }
  // Arabic comma/semicolon/question mark are UAX #24 Common so they inherit adjacent script.
  if cp == 0x060CU || cp == 0x061BU || cp == 0x061FU {
    return Common
  }
  if (cp >= 0x0600U && cp <= 0x06FFU) ||
    (cp >= 0x0750U && cp <= 0x077FU) ||
    (cp >= 0x08A0U && cp <= 0x08FFU) ||
    (cp >= 0xFB50U && cp <= 0xFDFFU) ||
    (cp >= 0xFE70U && cp <= 0xFEFFU) {
    return Arabic
  }
  if (cp >= 0x1100U && cp <= 0x11FFU) ||
    (cp >= 0x3040U && cp <= 0x309FU) ||
    (cp >= 0x30A0U && cp <= 0x30FFU) ||
    (cp >= 0x3130U && cp <= 0x318FU) ||
    (cp >= 0x31F0U && cp <= 0x31FFU) ||
    (cp >= 0x3400U && cp <= 0x4DBFU) ||
    (cp >= 0x4E00U && cp <= 0x9FFFU) ||
    (cp >= 0xAC00U && cp <= 0xD7AFU) ||
    (cp >= 0xF900U && cp <= 0xFAFFU) ||
    (cp >= 0x20000U && cp <= 0x2EBEFU) {
    return Cjk
  }
  Common
}

///|
fn is_concrete_script(script : TextScript) -> Bool {
  script != Common && script != Inherited
}

///|
fn open_bracket_for_close(cp : UInt32) -> UInt32? {
  match cp {
    0x0029U => Some(0x0028U) // ()
    0x005DU => Some(0x005BU) // []
    0x007DU => Some(0x007BU) // {}
    0x00BBU => Some(0x00ABU) // «»
    0x3009U => Some(0x3008U) // 〈〉
    0x300BU => Some(0x300AU) // 《》
    0x300DU => Some(0x300CU) // 「」
    0x300FU => Some(0x300EU) // 『』
    0x3011U => Some(0x3010U) // 【】
    0x3015U => Some(0x3014U) // 〔〕
    0xFF09U => Some(0xFF08U) // （）
    _ => None
  }
}

///|
fn is_open_bracket(cp : UInt32) -> Bool {
  cp == 0x0028U ||
  cp == 0x005BU ||
  cp == 0x007BU ||
  cp == 0x00ABU ||
  cp == 0x3008U ||
  cp == 0x300AU ||
  cp == 0x300CU ||
  cp == 0x300EU ||
  cp == 0x3010U ||
  cp == 0x3014U ||
  cp == 0xFF08U
}

///|
/// Resolves UAX #24 script inheritance with paired-bracket matching.
pub fn resolve_scripts(codepoints : ArrayView[UInt32]) -> Array[TextScript] {
  let len = codepoints.length()
  let out : Array[TextScript] = Array::make(len, Common)
  let raw : Array[TextScript] = Array::make(len, Common)
  for i in 0..<len {
    raw[i] = classify_script(codepoints[i])
  }
  let bracket_stack : Array[(UInt32, TextScript)] = []
  let mut last_concrete : TextScript? = None
  for i in 0..<len {
    let cp = codepoints[i]
    let sc = raw[i]
    if is_concrete_script(sc) {
      out[i] = sc
      last_concrete = Some(sc)
    } else if sc == Inherited {
      let resolved = if i > 0 && is_concrete_script(out[i - 1]) {
        out[i - 1]
      } else {
        match last_concrete {
          Some(prev) => prev
          None => Inherited
        }
      }
      out[i] = resolved
    } else if open_bracket_for_close(cp) is Some(opener) {
      let mut matched : TextScript? = None
      let mut j = bracket_stack.length() - 1
      while j >= 0 {
        if bracket_stack[j].0 == opener {
          matched = Some(bracket_stack[j].1)
          while bracket_stack.length() > j {
            ignore(bracket_stack.pop())
          }
          break
        }
        j -= 1
      }
      match matched {
        Some(prev) if is_concrete_script(prev) => out[i] = prev
        _ =>
          out[i] = match last_concrete {
            Some(prev) => prev
            None => Common
          }
      }
    } else {
      let chosen = match last_concrete {
        Some(prev) => prev
        None => Common
      }
      out[i] = chosen
      if is_open_bracket(cp) {
        bracket_stack.push((cp, chosen))
      }
    }
  }
  // Backfill leading Common/Inherited characters from the first strong script.
  let mut first_concrete : TextScript = Latin
  for i in 0..<len {
    if is_concrete_script(raw[i]) {
      first_concrete = raw[i]
      break
    }
  }
  for i in 0..<len {
    if !is_concrete_script(out[i]) {
      out[i] = first_concrete
    }
  }
  out
}

///|
#derive(Eq)
priv enum BidiClass {
  L
  R
  EN
  N
}

///|
fn classify_bidi(cp : UInt32) -> BidiClass {
  if (cp >= 0x0030U && cp <= 0x0039U) ||
    (cp >= 0x0660U && cp <= 0x0669U) ||
    (cp >= 0x06F0U && cp <= 0x06F9U) {
    return EN
  }
  match classify_script(cp) {
    Arabic | Hebrew => R
    Latin | Cjk | Cyrillic => L
    Common | Inherited => N
  }
}

///|
fn is_bidi_whitespace(cp : UInt32) -> Bool {
  cp == 0x0020U ||
  cp == 0x0009U ||
  cp == 0x00A0U ||
  cp == 0x2002U ||
  cp == 0x2003U ||
  cp == 0x3000U
}

///|
/// Computes UAX #9 embedding levels for a logical sequence of codepoints.
pub fn resolve_bidi_levels(
  codepoints : ArrayView[UInt32],
  base_direction : TextDirection,
) -> Array[Int32] {
  let len = codepoints.length()
  let base_level = match base_direction {
    Ltr => 0
    Rtl => 1
  }
  let base_strong : BidiClass = match base_direction {
    Ltr => L
    Rtl => R
  }
  let classes : Array[BidiClass] = Array::make(len, N)
  for i in 0..<len {
    classes[i] = classify_bidi(codepoints[i])
  }
  // Weak rule W7/EN resolution: treat EN as L when preceded by strong L (or base LTR).
  // Rule N1/N2: resolve neutral/inherited runs from surrounding strong directions.
  let effective : Array[BidiClass] = Array::make(len, base_strong)
  let mut i = 0
  while i < len {
    if classes[i] != N {
      effective[i] = classes[i]
      i += 1
      continue
    }
    let start = i
    while i < len && classes[i] == N {
      i += 1
    }
    let prev_strong = if start == 0 {
      base_strong
    } else {
      match effective[start - 1] {
        EN => R
        other => other
      }
    }
    let next_strong = if i >= len {
      base_strong
    } else {
      match classes[i] {
        EN => R
        N => base_strong
        other => other
      }
    }
    let fill = if prev_strong == next_strong {
      prev_strong
    } else {
      base_strong
    }
    for j in start..<i {
      effective[j] = fill
    }
  }
  let levels : Array[Int32] = Array::make(len, base_level)
  for j in 0..<len {
    levels[j] = match base_direction {
      Ltr =>
        match effective[j] {
          R => 1
          L | EN | N => 0
        }
      Rtl =>
        match effective[j] {
          R => 1
          L | EN => 2
          N => 1
        }
    }
  }
  levels
}

///|
/// Applies UAX #9 rule L1 to reset trailing whitespace levels on a line.
pub fn apply_bidi_l1(
  codepoints : ArrayView[UInt32],
  levels : Array[Int32],
  base_direction : TextDirection,
) -> Unit {
  let base_level = match base_direction {
    Ltr => 0
    Rtl => 1
  }
  let mut i = levels.length() - 1
  while i >= 0 && is_bidi_whitespace(codepoints[i]) {
    levels[i] = base_level
    i -= 1
  }
}

///|
/// Computes UAX #9 rule L2 visual-order permutation indices from logical levels.
pub fn visual_order_indices(levels : ArrayView[Int32]) -> Array[Int32] {
  let len = levels.length()
  let indices : Array[Int32] = Array::make(len, 0)
  if len == 0 {
    return indices
  }
  let mut max_level = 0
  let mut min_odd = 128
  for i in 0..<len {
    indices[i] = i
    let lvl = levels[i]
    if lvl > max_level {
      max_level = lvl
    }
    if (lvl & 1) == 1 && lvl < min_odd {
      min_odd = lvl
    }
  }
  if min_odd == 128 {
    return indices
  }
  let mut cur_lvl = max_level
  while cur_lvl >= min_odd {
    let mut i = 0
    while i < len {
      if levels[indices[i]] >= cur_lvl {
        let start = i
        while i < len && levels[indices[i]] >= cur_lvl {
          i += 1
        }
        let mut lo = start
        let mut hi = i - 1
        while lo < hi {
          let tmp = indices[lo]
          indices[lo] = indices[hi]
          indices[hi] = tmp
          lo += 1
          hi -= 1
        }
      } else {
        i += 1
      }
    }
    cur_lvl -= 1
  }
  indices
}

///|
fn glyph_is_rtl(line : ShapedLine, idx : Int32) -> Bool {
  if idx >= 0 && idx < line.bidi_levels.length() {
    (line.bidi_levels[idx] & 1) == 1
  } else {
    false
  }
}

///|
fn glyph_utf16_len(line : ShapedLine, idx : Int32) -> Int32 {
  if idx >= 0 && idx < line.glyph_utf16_lens.length() {
    line.glyph_utf16_lens[idx]
  } else {
    1
  }
}

///|
fn glyph_leading_edge(line : ShapedLine, idx : Int32) -> Double {
  let g = line.glyphs[idx]
  if glyph_is_rtl(line, idx) {
    g.x + g.advance
  } else {
    g.x
  }
}

///|
fn glyph_trailing_edge(line : ShapedLine, idx : Int32) -> Double {
  let g = line.glyphs[idx]
  if glyph_is_rtl(line, idx) {
    g.x
  } else {
    g.x + g.advance
  }
}

///|
/// Maps a Parley-style logical `TextCursor` with affinity to its visual X coordinate.
pub fn cursor_x(line : ShapedLine, cursor : TextCursor) -> Double {
  let len = line.glyphs.length()
  if len == 0 {
    return 0.0
  }
  let mut leading_idx : Int32? = None
  let mut trailing_idx : Int32? = None
  for i in 0..<len {
    let g = line.glyphs[i]
    let g_end = g.cluster + glyph_utf16_len(line, i)
    if g.cluster == cursor.offset {
      leading_idx = Some(i)
    }
    if g_end == cursor.offset {
      trailing_idx = Some(i)
    }
  }
  match cursor.affinity {
    Leading =>
      match leading_idx {
        Some(idx) => glyph_leading_edge(line, idx)
        None =>
          match trailing_idx {
            Some(idx) => glyph_trailing_edge(line, idx)
            None =>
              if cursor.offset <= line.start_utf16 {
                line.glyphs[0].x
              } else {
                let last = line.glyphs[len - 1]
                last.x + last.advance
              }
          }
      }
    Trailing =>
      match trailing_idx {
        Some(idx) => glyph_trailing_edge(line, idx)
        None =>
          match leading_idx {
            Some(idx) => glyph_leading_edge(line, idx)
            None =>
              if cursor.offset <= line.start_utf16 {
                line.glyphs[0].x
              } else {
                let last = line.glyphs[len - 1]
                last.x + last.advance
              }
          }
      }
  }
}

///|
/// Hit-tests a visual X coordinate on `line` and returns a Parley-style `TextCursor`.
pub fn hit_test_line(line : ShapedLine, x : Double) -> TextCursor {
  let len = line.glyphs.length()
  if len == 0 {
    return { offset: line.start_utf16, affinity: Leading, }
  }
  let first = line.glyphs[0]
  if x <= first.x {
    return if glyph_is_rtl(line, 0) {
      { offset: first.cluster + glyph_utf16_len(line, 0), affinity: Trailing, }
    } else {
      { offset: first.cluster, affinity: Leading, }
    }
  }
  let last_idx = len - 1
  let last = line.glyphs[last_idx]
  if x >= last.x + last.advance {
    return if glyph_is_rtl(line, last_idx) {
      { offset: last.cluster, affinity: Leading, }
    } else {
      {
        offset: last.cluster + glyph_utf16_len(line, last_idx),
        affinity: Trailing,
      }
    }
  }
  for i in 0..<len {
    let g = line.glyphs[i]
    let g_end = g.x + g.advance
    if x <= g_end {
      let mid = g.x + g.advance * 0.5
      let c_end = g.cluster + glyph_utf16_len(line, i)
      return if glyph_is_rtl(line, i) {
        if x >= mid {
          { offset: g.cluster, affinity: Leading, }
        } else {
          { offset: c_end, affinity: Trailing, }
        }
      } else if x < mid {
        { offset: g.cluster, affinity: Leading, }
      } else {
        { offset: c_end, affinity: Trailing, }
      }
    }
  }
  {
    offset: last.cluster + glyph_utf16_len(line, last_idx),
    affinity: Trailing,
  }
}
