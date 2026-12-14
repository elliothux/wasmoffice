///|
#derive(ToJson)
pub(all) struct Glyph {
  id : UInt32
  cluster : Int32
  font : Int32
  // An empty key retains the glyph's position and text without painting ink.
  outline : String
  strokeWidth : Double
  x : Double
  y : Double
  scale : Double
  advance : Int32
  yAdvance : Int32
  xOffset : Int32
  yOffset : Int32
}

///|
pub extend Glyph with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Outline {
  key : String
  path : String
}

///|
pub extend Outline with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GlyphRun {
  start : Int32
  end : Int32
  level : Int32
  font : Int32
  script : String
  language : String
}

///|
pub extend GlyphRun with ToJson::{to_json}

///|
#derive(Eq, ToJson)
pub(all) struct FontInfo {
  identity : String
  face : Int32
  variation : String
  upem : Int32
  sha256 : String
  ascent : Int32
  descent : Int32
  bbox : Array[Int32]
  capHeight : Int32
  italicAngle : Double
}

///|
pub extend FontInfo with Eq::{equal, not_equal}

///|
pub extend FontInfo with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GlyphDiagnostic {
  code : String
  cluster : Int32
  codepoint : Int32
}

///|
pub extend GlyphDiagnostic with ToJson::{to_json}

///|
fn ShapeBatch::can_paint_missing_glyphs(self : ShapeBatch) -> Bool {
  let mut missing_cluster = -1
  for diagnostic in self.diagnostics {
    match diagnostic.code {
      "missing-glyph" => missing_cluster = diagnostic.cluster
      "unsupported-emoji" if diagnostic.cluster == missing_cluster &&
        @unicode.is_emoji_presentation(
          diagnostic.codepoint.reinterpret_as_uint(),
        ) => ()
      _ => return false
    }
  }
  true
}

///|
fn ShapeBatch::preview_glyphs(
  self : ShapeBatch,
  glyphs : Array[Glyph],
) -> Array[Glyph] {
  if self.diagnostics.is_empty() {
    return glyphs
  }
  let blank = Set([])
  for diagnostic in self.diagnostics {
    if diagnostic.code == "unsupported-emoji" &&
      @unicode.is_emoji_presentation(diagnostic.codepoint.reinterpret_as_uint()) {
      blank.insert(diagnostic.cluster)
    }
  }
  if blank.is_empty() {
    return glyphs
  }
  glyphs.map(glyph => {
    if glyph.id == 0U && blank.contains(glyph.cluster) {
      { ..glyph, outline: "", strokeWidth: 0, }
    } else {
      glyph
    }
  })
}

///|
#derive(ToJson)
pub(all) struct ShapeBatch {
  text : String
  carets : Array[Caret]
  glyphs : Array[Glyph]
  outlines : Array[Outline]
  runs : Array[GlyphRun]
  fonts : Array[FontInfo]
  diagnostics : Array[GlyphDiagnostic]
  width : Double
  fontBytes : Int32
  outlineBytes : Int32
}

///|
pub extend ShapeBatch with ToJson::{to_json}
