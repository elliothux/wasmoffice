///|
#derive(ToJson)
pub(all) struct EastAsianTypography {
  kinsoku : Bool?
  spaceLetters : Bool?
  spaceNumbers : Bool?
  compression : String
  language : String
  runLanguages : Array[(Int32, String)]
  before : (String, String)?
  after : (String, String)?
  characterGrid : CharacterGrid?
}

///|
pub extend EastAsianTypography with ToJson::{to_json}

///|
pub fn EastAsianTypography::new() -> EastAsianTypography {
  {
    kinsoku: None,
    spaceLetters: None,
    spaceNumbers: None,
    compression: "doNotCompress",
    language: "",
    runLanguages: [],
    before: None,
    after: None,
    characterGrid: None,
  }
}

///|
fn kinsoku_characters(rule : (String, String)?, language : String) -> String {
  guard rule is Some((target, characters)) else { return "" }
  if language.is_empty() || language == target {
    characters
  } else {
    ""
  }
}

///|
fn Paragraph::kinsoku_boundaries(
  self : Paragraph,
  spans : Array[MeasuredSpan],
) -> Set[Int32] {
  let result = Set([])
  guard self.eastAsian is Some(typography) &&
    typography.kinsoku != Some(false) &&
    (typography.before is Some(_) || typography.after is Some(_)) else {
    return result
  }
  let languages = Map::from_array(typography.runLanguages)
  for measured in spans {
    let language = languages
      .get(measured.span.node)
      .unwrap_or(typography.language)
    let before = kinsoku_characters(typography.before, language)
    let after = kinsoku_characters(typography.after, language)
    if before.is_empty() && after.is_empty() {
      continue
    }
    let mut offset = measured.start
    for character in measured.span.logical_text() {
      if before.iter().any(value => value == character) {
        result.insert(offset)
      }
      offset += if character.to_int() > 0xffff { 2 } else { 1 }
      if after.iter().any(value => value == character) {
        result.insert(offset)
      }
    }
  }
  result.remove(0)
  if spans.last() is Some(last) {
    result.remove(last.end)
  }
  result
}

///|
fn cjk_punctuation(ch : Char) -> Bool {
  ch
  is ('、'
  | '。'
  | '〈'..<='』'
  | '【'..<='】'
  | '〔'..<='〛'
  | '！'
  | '（'
  | '）'
  | '，'
  | '．'
  | '：'
  | '；'
  | '？'
  | '［'
  | '］'
  | '｛'
  | '｝'
  | '｟'
  | '｠')
}

///|
fn east_asian_compression(ch : Char, kana : Bool) -> Double {
  if cjk_punctuation(ch) {
    0.5
  } else if kana && ch is ('ぁ'..<='ゖ' | 'ァ'..<='ヺ' | 'ㇰ'..<='ㇿ') {
    0.12
  } else {
    0
  }
}

///|
fn Paragraph::east_asian_breaks(
  self : Paragraph,
  text : String,
  boundaries : Array[Int32],
  forbidden : Set[Int32],
) -> Array[(Int32, @linebreak.BreakOpportunity)] {
  let standard = @linebreak.linebreaks(text)
  guard self.eastAsian is Some(typography) else { return standard }
  if typography.kinsoku != Some(false) {
    if forbidden.is_empty() {
      return standard
    }
    return standard.filter(pair => {
      let (offset, kind) = pair
      kind is @linebreak.Mandatory || !forbidden.contains(offset)
    })
  }
  let opportunities = Map::from_array(standard)
  for index in 1..<(boundaries.length() - 1) {
    let offset = boundaries[index]
    if !opportunities.contains(offset) &&
      text.get_char(boundaries[index - 1]) is Some(left) &&
      text.get_char(offset) is Some(right) &&
      (cjk_punctuation(left) || cjk_punctuation(right)) &&
      character_font_class(left.to_uint(), 0) == 1 &&
      character_font_class(right.to_uint(), 0) == 1 {
      opportunities[offset] = @linebreak.Allowed
    }
  }
  let result = opportunities.to_array()
  result.sort_by_key(pair => pair.0)
  result
}

///|
fn kinsoku_retreat(
  forbidden : Set[Int32],
  boundaries : Array[Int32],
  start : Int32,
  end : Int32,
  forced : Bool,
) -> Int32 {
  guard !forced &&
    forbidden.contains(end) &&
    boundaries.binary_search(end) is Ok(index) else {
    return end
  }
  for i = index - 1; i >= 0 && boundaries[i] > start; i = i - 1 {
    let boundary = boundaries[i]
    if !forbidden.contains(boundary) {
      return boundary
    }
  }
  end
}
