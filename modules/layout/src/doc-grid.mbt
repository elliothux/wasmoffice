///|
#derive(ToJson)
pub(all) struct CharacterGrid {
  pitch : Double
  allScripts : Bool
}

///|
pub extend CharacterGrid with ToJson::{to_json}

///|
fn CharacterGrid::advance(
  self : CharacterGrid,
  character : Char,
  width : Double,
) -> Double {
  if width > 0 &&
    (
      character_font_class(character.to_uint(), 0) == 1 ||
      (self.allScripts && letter_numeric_character(character))
    ) {
    ((width - 0.000000001) / self.pitch).ceil().max(1) * self.pitch
  } else {
    width
  }
}
