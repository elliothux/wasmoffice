///|
fn SourceFont::text_op(
  self : SourceFont,
  state : @pdflite.PdfContentTextState,
  ctm : @geometry.TransformMatrix,
  op : @content.PdfContentOp,
) -> @pdflite.PdfContentTextOpResult raise {
  guard self.cmap is Some(cmap) && self.font is PdfFontCIDKeyed(font) else {
    return state.content_apply_text_op(self.font, ctm, op)
  }
  let identity = @pdflite.PdfFontCIDKeyed({
    ..font,
    encoding: @pdflite.PdfPredefinedCMap(
      pdf_name(if cmap.vertical { "Identity-V" } else { "Identity-H" }),
    ),
  })
  let state = state.content_apply_text_state_op(op)
  let operands = match op {
    Op_Tj(bytes) | Op_quote(bytes) | Op_double_quote(_, _, bytes) =>
      [@syntax.PdfString(bytes)]
    Op_TJ(PdfArray(operands)) => operands
    _ => []
  }
  let layout = state.content_text_layout(ctm)
  let glyphs = []
  let mut text_matrix = layout.text_matrix
  for operand in operands {
    if operand is PdfString(bytes) {
      let codes = cmap.codes(bytes)
      let ids = codes.map(pair => self.cid_code(pair.0))
      let encoded = Bytes::makei(ids.length() * 2, index => {
        let cid = ids[index / 2]
        (if index % 2 == 0 { cid >> 8 } else { cid }).to_byte()
      })
      if layout.word_spacing == 0 {
        let result = identity.content_text_layout_of_bytes(encoded, {
          ..layout,
          text_matrix,
        })
        for i, glyph in result.glyphs {
          glyphs.push({ ..glyph, charcode: codes[i].0, })
        }
        text_matrix = result.text_matrix
      } else {
        for i, code in codes {
          let result = identity.content_text_layout_of_bytes(
            encoded[i * 2:i * 2 + 2],
            { ..layout, text_matrix, word_spacing: 0, },
          )
          let glyph = result.glyphs[0]
          let space = if code == (32, 1) { layout.word_spacing } else { 0.0 }
          let x = if cmap.vertical {
            0.0
          } else {
            space * layout.horizontal_scaling
          }
          let y = if cmap.vertical { space } else { 0.0 }
          glyphs.push({
            ..glyph,
            charcode: code.0,
            advance_x: glyph.advance_x + x,
            advance_y: glyph.advance_y + y,
          })
          text_matrix = @geometry.transform_matrix_compose(
            result.text_matrix,
            @geometry.transform_translate(x, y),
          )
        }
      }
    } else {
      text_matrix = identity.content_text_layout_of_tj_array([operand], {
          ..layout,
          text_matrix,
        }).text_matrix
    }
  }
  { text_state: { ..state, text_matrix, }, glyphs, }
}

///|
fn SourceFont::cid_code(self : SourceFont, code : Int32) -> Int32 {
  match self.cmap {
    Some(cmap) => cmap.cid(code.reinterpret_as_uint()).unwrap_or(0)
    None => code
  }
}

///|
fn cmap_direct_unicode(name : String, code : Int32) -> String? {
  guard name.has_prefix("Uni") else { return None }
  if name.contains("-UTF32-") {
    return code.to_char().map(value => value.to_string())
  }
  let size = if name.contains("-UTF8-") {
    if code >= 0 && code <= 0x7f {
      1
    } else if code >= 0 && code <= 0xffff {
      2
    } else if code >= 0 && code <= 0xffffff {
      3
    } else {
      4
    }
  } else if name.contains("-UCS2-") || name.contains("-UTF16-") {
    if code >= 0 && code <= 0xffff {
      2
    } else {
      4
    }
  } else {
    return None
  }
  let bytes = Bytes::makei(size, i => (code >> ((size - 1 - i) * 8)).to_byte())
  if name.contains("-UTF8-") {
    try @utf8.decode(bytes) catch {
      _ => None
    } noraise {
      text => Some(text)
    }
  } else {
    try @utf16.decode(bytes, endianness=Big) catch {
      _ => None
    } noraise {
      text => Some(text)
    }
  }
}
