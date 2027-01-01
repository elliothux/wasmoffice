///|
/// Parley-style cursor affinity at line-wrap and BiDi boundaries.
#derive(Eq, Hash, Debug)
pub(all) enum CursorAffinity {
  Leading
  Trailing
}

///|
/// Logical UTF-16 text cursor with visual boundary affinity.
#derive(Eq, Hash, Debug)
pub(all) struct TextCursor {
  offset : Int32
  affinity : CursorAffinity
}

///|
/// Base paragraph or run direction.
#derive(Eq, Hash, Debug)
pub(all) enum TextDirection {
  Ltr
  Rtl
}

///|
/// UAX #24 script subset used for deterministic shaping and run segmentation.
#derive(Eq, Hash, Debug)
pub(all) enum TextScript {
  Latin
  Cjk
  Arabic
  Hebrew
  Cyrillic
  Common
  Inherited
}

///|
/// Immutable run/paragraph styling inputs for deterministic text layout.
#derive(Eq, Debug)
pub(all) struct TextStyle {
  font_family : String
  font_size_pt : Double
  weight : Int32
  italic : Bool
  line_height_mult : Double
  letter_spacing_pt : Double
  tab_stop_pt : Double
  base_direction : TextDirection
}

///|
pub fn TextStyle::default() -> TextStyle {
  {
    font_family: "",
    font_size_pt: 12.0,
    weight: 400,
    italic: false,
    line_height_mult: 1.2,
    letter_spacing_pt: 0.0,
    tab_stop_pt: 36.0,
    base_direction: Ltr,
  }
}

///|
/// One visually positioned glyph preserving its logical UTF-16 cluster offset.
#derive(Eq, Debug)
pub(all) struct PositionedGlyph {
  face_id : UInt64
  face_version : UInt64
  glyph_id : UInt32
  cluster : Int32
  x : Double
  y : Double
  advance : Double
  is_missing : Bool
}

///|
/// One visually ordered shaped line with BiDi levels and UTF-16 cluster spans.
#derive(Eq, Debug)
pub(all) struct ShapedLine {
  start_utf16 : Int32
  end_utf16 : Int32
  width : Double
  ascent : Double
  descent : Double
  height : Double
  glyphs : ReadOnlyArray[PositionedGlyph]
  bidi_levels : ReadOnlyArray[Int32]
  glyph_utf16_lens : ReadOnlyArray[Int32]
}

///|
/// Complete shaped and wrapped paragraph along with exact font dependencies.
#derive(Eq, Debug)
pub(all) struct ShapedParagraph {
  lines : ReadOnlyArray[ShapedLine]
  total_height : Double
  max_line_width : Double
  used_faces : ReadOnlyArray[@fonts.FontFaceRef]
  missed_codepoints : ReadOnlyArray[UInt32]
  language : String
  compat_mode : String
  shaping_flags : UInt32
}

///|
/// Decoded Unicode scalar value paired with its UTF-16 offset and code-unit length.
pub(all) struct DecodedChar {
  codepoint : UInt32
  utf16_offset : Int32
  utf16_len : Int32
}
