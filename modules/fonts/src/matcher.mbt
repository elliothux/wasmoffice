///|
#derive(Eq, Debug)
pub(all) struct FontRequest {
  family : String
  lang : String
  script : String
  generic : GenericFamily
  weight : Int32
  stretch : Double
  italic : Bool
  oblique_angle : Double
  prefer_color : Bool
  embedded_only : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct CatalogEntry {
  source_face : SourceFace
  content_face : ContentFace?
  file_id : String
  face_index : Int32
  source_priority : Int32
  trust_level : TrustLevel
  is_embedded : Bool
  is_host_override : Bool
  families : Array[String]
  localized_families : Map[String, String]
  metric_equivalents : Array[String]
  weight : Int32
  stretch : Double
  italic : Bool
  oblique_angle : Double
  generic : GenericFamily
  color_kind : ColorKind
  scripts : Array[String]
  coverage_blocks : Bytes?
  permissions : FontPermissions
  os2_version : Int32?
  fs_type_raw : Int32?
}

///|
pub fn normalize_family_name(name : String) -> String {
  let sb = StringBuilder(capacity=name.length())
  let mut pending_space = false
  let mut started = false
  for i in 0..<name.length() {
    let raw = name.code_unit_at(i).to_int()
    let half = if raw == 0x3000 {
      0x20
    } else if raw >= 0xFF01 && raw <= 0xFF5E {
      raw - 0xFEE0
    } else {
      raw
    }
    let cp = if half >= 0x41 && half <= 0x5A { half + 32 } else { half }
    if cp == 0x20 || cp == 0x09 || cp == 0x0A || cp == 0x0D {
      if started {
        pending_space = true
      }
      continue
    }
    if pending_space {
      sb.write_char(' ')
      pending_space = false
    }
    sb.write_char(cp.unsafe_to_char())
    started = true
  }
  sb.to_string()
}

///|
fn entry_matches_family(
  entry : CatalogEntry,
  normalized_target : String,
) -> Bool {
  if normalized_target.is_empty() {
    return false
  }
  for fam in entry.families {
    if normalize_family_name(fam) == normalized_target {
      return true
    }
  }
  for _, fam in entry.localized_families {
    if normalize_family_name(fam) == normalized_target {
      return true
    }
  }
  false
}

///|
fn array_contains_normalized(values : Array[String], target : String) -> Bool {
  if target.is_empty() {
    return false
  }
  for value in values {
    if normalize_family_name(value) == target {
      return true
    }
  }
  false
}

///|
fn matches_policy_alias(
  entry : CatalogEntry,
  req_family : String,
  policy : FontPolicy,
) -> Bool {
  if req_family.is_empty() {
    return false
  }
  for key, targets in policy.aliases {
    if normalize_family_name(key) != req_family {
      continue
    }
    for target in targets {
      let norm_target = normalize_family_name(target)
      if policy.mode is Strict &&
        !array_contains_normalized(policy.strict_allowed_aliases, norm_target) {
        continue
      }
      if entry_matches_family(entry, norm_target) {
        return true
      }
    }
  }
  false
}

///|
fn matches_metric_equivalent(
  entry : CatalogEntry,
  req_family : String,
  policy : FontPolicy,
) -> Bool {
  if req_family.is_empty() || !policy.allow_metric_equivalents {
    return false
  }
  if policy.mode is Strict &&
    !array_contains_normalized(
      policy.strict_allowed_metric_equivalents,
      req_family,
    ) {
    return false
  }
  array_contains_normalized(entry.metric_equivalents, req_family)
}

///|
fn default_families_for(
  generic : GenericFamily,
  policy : FontPolicy,
) -> Array[String] {
  match generic {
    SansSerif => policy.default_sans
    Serif => policy.default_serif
    Monospace => policy.default_mono
    Cjk => policy.default_cjk
    Math => policy.default_math
    Emoji => policy.default_emoji
    Symbol | Unknown => []
  }
}

///|
fn matches_script(entry : CatalogEntry, req_script : String) -> Bool {
  if req_script.is_empty() {
    return false
  }
  let target = normalize_family_name(req_script)
  for s in entry.scripts {
    if normalize_family_name(s) == target {
      return true
    }
  }
  false
}

///|
fn matches_lang(entry : CatalogEntry, req_lang : String) -> Bool {
  if req_lang.is_empty() {
    return false
  }
  let target = normalize_family_name(req_lang)
  for lang, _ in entry.localized_families {
    if normalize_family_name(lang) == target {
      return true
    }
  }
  false
}

///|
fn match_tier(
  entry : CatalogEntry,
  request : FontRequest,
  req_family : String,
  policy : FontPolicy,
) -> Int32? {
  let exact = entry_matches_family(entry, req_family)
  if entry.is_host_override && (exact || req_family.is_empty()) {
    return Some(0)
  }
  if entry.is_embedded && exact {
    return Some(0)
  }
  if exact {
    return Some(1)
  }
  if matches_policy_alias(entry, req_family, policy) ||
    matches_metric_equivalent(entry, req_family, policy) {
    return Some(2)
  }
  if request.generic != Unknown {
    if entry.generic == request.generic {
      return Some(3)
    }
    for def_fam in default_families_for(request.generic, policy) {
      if entry_matches_family(entry, normalize_family_name(def_fam)) {
        return Some(3)
      }
    }
  } else if !request.script.is_empty() && matches_script(entry, request.script) {
    return Some(3)
  }
  None
}

///|
fn stretch_score(
  entry_stretch : Double,
  req_stretch : Double,
) -> (Int32, Double) {
  let diff = (entry_stretch - req_stretch).abs()
  if entry_stretch == req_stretch {
    return (0, 0.0)
  }
  if req_stretch <= 100.0 {
    if entry_stretch < req_stretch {
      (1, diff)
    } else {
      (2, diff)
    }
  } else if entry_stretch > req_stretch {
    (1, diff)
  } else {
    (2, diff)
  }
}

///|
fn style_score(entry : CatalogEntry, request : FontRequest) -> (Int32, Double) {
  if request.italic {
    if entry.italic {
      (0, 0.0)
    } else if entry.oblique_angle > 0.0 {
      (1, (entry.oblique_angle - 14.0).abs())
    } else if entry.oblique_angle < 0.0 {
      (2, entry.oblique_angle.abs())
    } else {
      (3, 0.0)
    }
  } else if request.oblique_angle != 0.0 {
    if entry.oblique_angle == request.oblique_angle {
      (0, 0.0)
    } else if entry.oblique_angle != 0.0 &&
      (entry.oblique_angle > 0.0) == (request.oblique_angle > 0.0) {
      (1, (entry.oblique_angle - request.oblique_angle).abs())
    } else if entry.italic {
      (2, 0.0)
    } else if entry.oblique_angle != 0.0 {
      (3, (entry.oblique_angle - request.oblique_angle).abs())
    } else {
      (4, 0.0)
    }
  } else if !entry.italic && entry.oblique_angle == 0.0 {
    (0, 0.0)
  } else if entry.oblique_angle > 0.0 {
    (1, entry.oblique_angle)
  } else if entry.italic {
    (2, 0.0)
  } else {
    (3, entry.oblique_angle.abs())
  }
}

///|
fn weight_score(entry_weight : Int32, req_weight : Int32) -> (Int32, Int32) {
  if entry_weight == req_weight {
    return (0, 0)
  }
  if req_weight == 400 {
    if entry_weight == 500 {
      (1, 0)
    } else if entry_weight < 400 {
      (2, 400 - entry_weight)
    } else {
      (3, entry_weight - 400)
    }
  } else if req_weight == 500 {
    if entry_weight == 400 {
      (1, 0)
    } else if entry_weight < 400 {
      (2, 400 - entry_weight)
    } else {
      (3, entry_weight - 500)
    }
  } else if req_weight > 400 && req_weight < 500 {
    if entry_weight > req_weight && entry_weight <= 500 {
      (1, entry_weight - req_weight)
    } else if entry_weight < req_weight {
      (2, req_weight - entry_weight)
    } else {
      (3, entry_weight - req_weight)
    }
  } else if req_weight < 400 {
    if entry_weight < req_weight {
      (1, req_weight - entry_weight)
    } else {
      (2, entry_weight - req_weight)
    }
  } else if entry_weight > req_weight {
    (1, entry_weight - req_weight)
  } else {
    (2, req_weight - entry_weight)
  }
}

///|
fn compare_int(a : Int32, b : Int32) -> Int32 {
  if a < b {
    -1
  } else if a > b {
    1
  } else {
    0
  }
}

///|
fn compare_double(a : Double, b : Double) -> Int32 {
  if a < b {
    -1
  } else if a > b {
    1
  } else {
    0
  }
}

///|
fn compare_str(a : String, b : String) -> Int32 {
  a.compare(b)
}

///|
pub fn match_font_candidates(
  catalog : Array[CatalogEntry],
  request : FontRequest,
  policy : FontPolicy,
) -> Array[CatalogEntry] {
  let req_family = normalize_family_name(request.family)
  let ranked : Array[(Int32, CatalogEntry)] = []
  for entry in catalog {
    if request.embedded_only && !entry.is_embedded {
      continue
    }
    if match_tier(entry, request, req_family, policy) is Some(tier) {
      ranked.push((tier, entry))
    }
  }
  ranked.sort_by((lhs, rhs) => {
    let (lt, le) = lhs
    let (rt, re) = rhs
    let c_tier = compare_int(lt, rt)
    if c_tier != 0 {
      return c_tier
    }
    if request.prefer_color {
      let lc = if le.color_kind != None { 0 } else { 1 }
      let rc = if re.color_kind != None { 0 } else { 1 }
      let c_col = compare_int(lc, rc)
      if c_col != 0 {
        return c_col
      }
    }
    if lt == 3 {
      let l_sl = (if matches_script(le, request.script) { 0 } else { 2 }) +
        (if matches_lang(le, request.lang) { 0 } else { 1 })
      let r_sl = (if matches_script(re, request.script) { 0 } else { 2 }) +
        (if matches_lang(re, request.lang) { 0 } else { 1 })
      let c_sl = compare_int(l_sl, r_sl)
      if c_sl != 0 {
        return c_sl
      }
    }
    let (ls1, ls2) = stretch_score(le.stretch, request.stretch)
    let (rs1, rs2) = stretch_score(re.stretch, request.stretch)
    let c_s1 = compare_int(ls1, rs1)
    if c_s1 != 0 {
      return c_s1
    }
    let c_s2 = compare_double(ls2, rs2)
    if c_s2 != 0 {
      return c_s2
    }
    let (lst1, lst2) = style_score(le, request)
    let (rst1, rst2) = style_score(re, request)
    let c_st1 = compare_int(lst1, rst1)
    if c_st1 != 0 {
      return c_st1
    }
    let c_st2 = compare_double(lst2, rst2)
    if c_st2 != 0 {
      return c_st2
    }
    let (lw1, lw2) = weight_score(le.weight, request.weight)
    let (rw1, rw2) = weight_score(re.weight, request.weight)
    let c_w1 = compare_int(lw1, rw1)
    if c_w1 != 0 {
      return c_w1
    }
    let c_w2 = compare_int(lw2, rw2)
    if c_w2 != 0 {
      return c_w2
    }
    let c_pri = compare_int(le.source_priority, re.source_priority)
    if c_pri != 0 {
      return c_pri
    }
    let l_sfnt = match le.content_face {
      Some(cf) => cf.sfnt_key
      None => ""
    }
    let r_sfnt = match re.content_face {
      Some(cf) => cf.sfnt_key
      None => ""
    }
    let c_sfnt = compare_str(l_sfnt, r_sfnt)
    if c_sfnt != 0 {
      return c_sfnt
    }
    let c_idx = compare_int(le.face_index, re.face_index)
    if c_idx != 0 {
      return c_idx
    }
    let c_sk = compare_str(le.source_face.source_key, re.source_face.source_key)
    if c_sk != 0 {
      return c_sk
    }
    compare_str(le.source_face.face_id, re.source_face.face_id)
  })
  ranked.map(pair => pair.1)
}
