///|
fn TextProbe::best_matching_loaded(
  self : TextProbe,
  predicate : (Int32, Font) -> Bool,
  bold : Bool,
  italic : Bool,
) -> String? {
  let mut best_id : String? = None
  let mut best_score : Int32 = 99
  for idx, font in self.fonts {
    if font.source_scoped || !predicate(idx, font) {
      continue
    }
    let (fb, fi) = self.font_style(idx) catch { _ => (false, false) }
    let score = (if fb == bold { 0 } else { 2 }) +
      (if fi == italic { 0 } else { 1 })
    if score < best_score {
      best_score = score
      best_id = Some(font.identity)
    }
  }
  best_id
}

///|
fn TextProbe::loaded_family_matches(
  self : TextProbe,
  idx : Int32,
  font : Font,
  norm_target : String,
) -> Bool {
  if @fonts.normalize_family_name(font.identity) == norm_target {
    return true
  }
  let fam_name = self.font_family(idx) catch { _ => "" }
  !fam_name.is_empty() && @fonts.normalize_family_name(fam_name) == norm_target
}

///|
fn TextProbe::fallback_loaded_identity(
  self : TextProbe,
  key : String,
  family : String,
  bold : Bool,
  italic : Bool,
  generic : @fonts.GenericFamily,
) -> String? {
  // Exact identity lookup always checks all loaded faces (including source-scoped PDF fonts).
  for font in self.fonts {
    if font.identity == key {
      return Some(font.identity)
    }
  }
  if !self.catalog.is_empty() && self.policy.mode is Strict {
    return None
  }
  let norm_family = @fonts.normalize_family_name(family)
  if !norm_family.is_empty() {
    if self.best_matching_loaded(
        (idx, font) => self.loaded_family_matches(idx, font, norm_family),
        bold,
        italic,
      )
      is Some(id) {
      return Some(id)
    }
    // Policy alias lookup across loaded faces.
    for alias_key, targets in self.policy.aliases {
      if @fonts.normalize_family_name(alias_key) != norm_family {
        continue
      }
      for target in targets {
        let norm_target = @fonts.normalize_family_name(target)
        if self.policy.mode is Strict &&
          !self.policy.strict_allowed_aliases
          .iter()
          .any(a => @fonts.normalize_family_name(a) == norm_target) {
          continue
        }
        if self.best_matching_loaded(
            (idx, font) => self.loaded_family_matches(idx, font, norm_target),
            bold,
            italic,
          )
          is Some(id) {
          return Some(id)
        }
      }
    }
    if self.policy.mode is Strict {
      return None
    }
  }
  if generic is @fonts.Math {
    let math_tag = @common.Tag::from_string("MATH")
    if self.best_matching_loaded(
        (idx, font) => {
          font.font.get_face().reference_table(math_tag) is Ok(_) ||
          @fonts.normalize_family_name(font.identity) == "math" ||
          self.policy.default_math
          .iter()
          .any(m => {
            self.loaded_family_matches(
              idx,
              font,
              @fonts.normalize_family_name(m),
            )
          })
        },
        bold,
        italic,
      )
      is Some(id) {
      return Some(id)
    }
  }
  let wildcard_key = "*" +
    (if bold { "|bold" } else { "" }) +
    (if italic { "|italic" } else { "" })
  for candidate in [wildcard_key, "*"] {
    for font in self.fonts {
      if !font.source_scoped && font.identity == candidate {
        return Some(font.identity)
      }
    }
  }
  self.best_matching_loaded((_, _) => true, bold, italic)
}
