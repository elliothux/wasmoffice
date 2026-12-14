///|
fn Session::east_asian_settings(
  self : Session,
) -> @layout.EastAsianTypography? raise @failure.Failure {
  guard self.settings_part() is Some(part) else { return None }
  let tree = WordTree::new(self.part_xml(part))
  let compression = tree
    .value(0, "characterSpacingControl")
    .unwrap_or("doNotCompress")
  let before = tree.line_break_characters("noLineBreaksBefore")
  let after = tree.line_break_characters("noLineBreaksAfter")
  if compression == "doNotCompress" && before is None && after is None {
    None
  } else {
    Some({ ..@layout.EastAsianTypography::new(), compression, before, after, })
  }
}

///|
fn WordTree::line_break_characters(
  self : WordTree,
  name : String,
) -> (String, String)? {
  guard self.child(0, name) is Some(id) &&
    self.nodes[id].attribute("lang", uri=word_uri) is Some(language) &&
    self.nodes[id].attribute("val", uri=word_uri) is Some(characters) else {
    return None
  }
  Some((language.to_lower(), characters))
}

///|
fn WordTree::east_asian_paragraph(
  self : WordTree,
  id : Int32,
  inherited : @layout.EastAsianTypography?,
) -> @layout.EastAsianTypography? {
  let kinsoku = self.east_asian_toggle(id, "kinsoku")
  let letters = self.east_asian_toggle(id, "autoSpaceDE")
  let numbers = self.east_asian_toggle(id, "autoSpaceDN")
  if kinsoku is None && letters is None && numbers is None {
    return inherited
  }
  let base = inherited.unwrap_or(@layout.EastAsianTypography::new())
  Some({
    ..base,
    kinsoku: if kinsoku is Some(_) {
      kinsoku
    } else {
      base.kinsoku
    },
    spaceLetters: if letters is Some(_) {
      letters
    } else {
      base.spaceLetters
    },
    spaceNumbers: if numbers is Some(_) {
      numbers
    } else {
      base.spaceNumbers
    },
  })
}

///|
fn WordTree::east_asian_toggle(
  self : WordTree,
  id : Int32,
  name : String,
) -> Bool? {
  guard self.child(id, name) is Some(child) && self.valid_on_off_property(child) else {
    return None
  }
  Some(
    !(self.nodes[child].attribute("val", uri=word_uri)
    is Some("0" | "false" | "off")),
  )
}
