///|
fn SourceFont::encoded_code(self : SourceFont, code : Int32) -> Bytes? {
  let size = if self.cmap is Some(cmap) {
    let value = code.reinterpret_as_uint()
    for size in 1..<=4 {
      if (size == 4 || value >> (size * 8) == 0U) && cmap.accepts(size, value) {
        break size
      }
    } nobreak {
      0
    }
  } else if self.cid {
    if code >= 0 && code <= 65535 {
      2
    } else {
      0
    }
  } else if code >= 0 && code <= 255 {
    1
  } else {
    0
  }
  if size == 0 {
    None
  } else {
    Some(Bytes::makei(size, i => (code >> ((size - i - 1) * 8)).to_byte()))
  }
}

///|
fn SourceFont::reverse_codes(
  self : SourceFont,
  text : String,
) -> Map[Char, (Int32, Bytes)?] raise {
  let needed = Set(text.iter().collect())
  let result : Map[Char, (Int32, Bytes)?] = Map([])
  fn add(code : Int32) -> Unit raise @pdfcore.PdfError {
    @pdfcore.sdk_check(1)
    guard (!self.cid || self.cid_code(code) > 0) &&
      self.unicode(code) is Some(value) &&
      value.iter().count() == 1 &&
      value.get_char(0) is Some(ch) &&
      needed.contains(ch) &&
      self.encoded_code(code) is Some(bytes) else {
      return
    }
    result[ch] = match result.get(ch) {
      None => Some((code, bytes))
      Some(Some((existing, _))) if existing == code => Some((code, bytes))
      _ => None
    }
  }
  if self.explicitUnicode {
    for (code, _) in self.unicodeMap.to_array() {
      add(code)
    }
  } else if self.cmap is Some(cmap) {
    let mut tables = Some(cmap)
    let mut count = 0
    while tables is Some(table) {
      for (low, high, _) in table.cids {
        let size = high.to_uint64() - low.to_uint64() + 1
        guard size <= (65536 - count).to_uint64() else {
          @failure.reject(
            "protected-content", "PDF reverse CMap exceeds the editable code budget",
          )
        }
        count += size.to_int()
        for i in 0..<size.to_int() {
          add((low + i.reinterpret_as_uint()).reinterpret_as_int())
        }
      }
      tables = table.parent
    }
  } else {
    let limit = if self.cid { 65536 } else { 256 }
    for code in 0..<limit {
      add(code)
    }
    // Standard simple-font encodings can map both space and nonbreaking space to the space glyph.
    if !self.cid && needed.contains(' ') && self.unicode(32) == Some(" ") {
      result[' '] = Some((32, b" "))
    }
  }
  result
}

///|
fn SourceFont::source_glyph(
  self : SourceFont,
  probe : @layout.TextProbe,
  font_index : Int32,
  code : Int32,
) -> (String, Int32, UInt32) raise @failure.Failure {
  if self.glyphs.get(code) is Some(Some(outline)) {
    return outline
  }
  let id = if self.cid && !self.substituted { self.cid_gid(code) } else { -1 }
  let encoded = source_unicode(encoded_font(self.font), code)
  let encoded = if self.substituted && (self.cid || encoded is None) {
    self.unicode(code)
  } else {
    encoded
  }
  let point = encoded
    .filter(text => text.iter().count() == 1)
    .map(text => text.iter().next().unwrap().to_int())
    .unwrap_or(if self.symbolic && !self.substituted { code } else { -1 })
  let outline = probe.source_glyph(
    font_index,
    id,
    if self.cid {
      ""
    } else {
      self.font.sdk_glyph_name(code)
    },
    point,
    self.symbolic && !self.substituted,
  )
  self.glyphs[code] = Some(outline)
  outline
}
