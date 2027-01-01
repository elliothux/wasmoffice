///|
#derive(Eq, Hash)
priv struct ShapeCacheKey {
  block_id : @base.NodeId
  kind_tag : Int32
  row_id : UInt64
  item_id : UInt64
  width_bits : UInt64
  indent_bits : UInt64
}

///|
priv struct CachedShape {
  text : String
  style : @text.TextStyle
  revision : UInt64
  paragraph : @text.ShapedParagraph
  style_dep : StyleDep
  env_primary_family : String
  env_fallback_families : ReadOnlyArray[String]
  env_language : String
  env_compat_mode : String
  env_shaping_flags : UInt32
}

///|
priv struct StyleDepBuilder {
  family_hint : String
  weight : Int32
  italic : Bool
  primary_face_ref : @fonts.FontFaceRef?
  used_faces : Array[@fonts.FontFaceRef]
  seen_faces : Map[@fonts.FontFaceRef, Bool]
  missed_cps : Array[UInt32]
  seen_missed : Map[UInt32, Bool]
}

///|
priv struct DepAccumulator {
  by_key : Map[(String, Int32, Bool), StyleDepBuilder]
  order : Array[(String, Int32, Bool)]
  used_faces : Array[@fonts.FontFaceRef]
  seen_faces : Map[@fonts.FontFaceRef, Bool]
  missed_cps : Array[UInt32]
  seen_missed : Map[UInt32, Bool]
  family_hints : Array[String]
  seen_hints : Map[String, Bool]
}

///|
fn DepAccumulator::new() -> DepAccumulator {
  {
    by_key: Map([]),
    order: [],
    used_faces: [],
    seen_faces: Map([]),
    missed_cps: [],
    seen_missed: Map([]),
    family_hints: [],
    seen_hints: Map([]),
  }
}

///|
fn DepAccumulator::add(self : DepAccumulator, dep : StyleDep) -> Unit {
  if !self.seen_hints.contains(dep.family_hint) {
    self.seen_hints[dep.family_hint] = true
    self.family_hints.push(dep.family_hint)
  }
  for face in dep.used_faces {
    if !self.seen_faces.contains(face) {
      self.seen_faces[face] = true
      self.used_faces.push(face)
    }
  }
  for cp in dep.missed_codepoints {
    if !self.seen_missed.contains(cp) {
      self.seen_missed[cp] = true
      self.missed_cps.push(cp)
    }
  }
  let key = (dep.family_hint, dep.weight, dep.italic)
  let builder = match self.by_key.get(key) {
    Some(existing) => existing
    None => {
      let created : StyleDepBuilder = {
        family_hint: dep.family_hint,
        weight: dep.weight,
        italic: dep.italic,
        primary_face_ref: dep.primary_face_ref,
        used_faces: [],
        seen_faces: Map([]),
        missed_cps: [],
        seen_missed: Map([]),
      }
      self.by_key[key] = created
      self.order.push(key)
      created
    }
  }
  for face in dep.used_faces {
    if !builder.seen_faces.contains(face) {
      builder.seen_faces[face] = true
      builder.used_faces.push(face)
    }
  }
  for cp in dep.missed_codepoints {
    if !builder.seen_missed.contains(cp) {
      builder.seen_missed[cp] = true
      builder.missed_cps.push(cp)
    }
  }
}

///|
fn DepAccumulator::finalize(
  self : DepAccumulator,
) -> (
  ReadOnlyArray[@fonts.FontFaceRef],
  ReadOnlyArray[UInt32],
  ReadOnlyArray[String],
  ReadOnlyArray[StyleDep],
) {
  let deps : Array[StyleDep] = []
  for key in self.order {
    if self.by_key.get(key) is Some(b) {
      deps.push({
        family_hint: b.family_hint,
        weight: b.weight,
        italic: b.italic,
        primary_face_ref: b.primary_face_ref,
        used_faces: ReadOnlyArray::from_array(b.used_faces),
        missed_codepoints: ReadOnlyArray::from_array(b.missed_cps),
      })
    }
  }
  (
    ReadOnlyArray::from_array(self.used_faces),
    ReadOnlyArray::from_array(self.missed_cps),
    ReadOnlyArray::from_array(self.family_hints),
    ReadOnlyArray::from_array(deps),
  )
}

///|
fn primary_face_ref_for_style(
  env : @fonts.LayoutFontEnv,
  style : @text.TextStyle,
) -> @fonts.FontFaceRef? {
  let pref : String? = if style.font_family.is_empty() {
    None
  } else {
    Some(style.font_family)
  }
  match
    env.primary_face_metrics(
      preferred_family?=pref,
      weight=style.weight,
      italic=style.italic,
    ) {
    Some(face) => Some(face.face_ref())
    None => None
  }
}

///|
fn make_style_dep(
  para : @text.ShapedParagraph,
  style : @text.TextStyle,
  env : @fonts.LayoutFontEnv,
) -> StyleDep {
  {
    family_hint: style.font_family,
    weight: style.weight,
    italic: style.italic,
    primary_face_ref: primary_face_ref_for_style(env, style),
    used_faces: para.used_faces,
    missed_codepoints: para.missed_codepoints,
  }
}

///|
fn style_dep_valid(
  dep : StyleDep,
  env : @fonts.LayoutFontEnv,
  expected_language : String,
  expected_compat_mode : String,
  expected_shaping_flags : UInt32,
) -> Bool {
  let pref : String? = if dep.family_hint.is_empty() {
    None
  } else {
    Some(dep.family_hint)
  }
  let cur_primary = match
    env.primary_face_metrics(
      preferred_family?=pref,
      weight=dep.weight,
      italic=dep.italic,
    ) {
    Some(face) => Some(face.face_ref())
    None => None
  }
  if cur_primary != dep.primary_face_ref {
    return false
  }
  env.dependency_still_valid(
    dep.used_faces,
    dep.missed_codepoints,
    dep.family_hint,
    weight=dep.weight,
    italic=dep.italic,
    expected_language~,
    expected_compat_mode~,
    expected_shaping_flags~,
  )
}

///|
fn cached_shape_env_valid(
  cached : CachedShape,
  env : @fonts.LayoutFontEnv,
) -> Bool {
  if env.primary_family != cached.env_primary_family ||
    env.fallback_families != cached.env_fallback_families ||
    env.language != cached.env_language ||
    env.compat_mode != cached.env_compat_mode ||
    env.shaping_flags != cached.env_shaping_flags {
    return false
  }
  style_dep_valid(
    cached.style_dep,
    env,
    cached.env_language,
    cached.env_compat_mode,
    cached.env_shaping_flags,
  )
}

///|
fn page_env_valid(page : PageLayout, env : @fonts.LayoutFontEnv) -> Bool {
  if env.primary_family != page.env_primary_family ||
    env.fallback_families != page.env_fallback_families ||
    env.language != page.env_language ||
    env.compat_mode != page.env_compat_mode ||
    env.shaping_flags != page.env_shaping_flags {
    return false
  }
  for dep in page.style_deps {
    if !style_dep_valid(
        dep,
        env,
        page.env_language,
        page.env_compat_mode,
        page.env_shaping_flags,
      ) {
      return false
    }
  }
  true
}

///|
fn template_uses_numpages(template : String) -> Bool {
  template.contains("{NUMPAGES}")
}

///|
fn replace_token(source : String, token : String, value : String) -> String {
  if token.is_empty() || !source.contains(token) {
    return source
  }
  let buf = StringBuilder()
  let src_len = source.length()
  let tok_len = token.length()
  let mut i = 0
  while i < src_len {
    if i + tok_len <= src_len {
      let mut matched = true
      for j in 0..<tok_len {
        if source[i + j] != token[j] {
          matched = false
          break
        }
      }
      if matched {
        buf.write_string(value)
        i += tok_len
        continue
      }
    }
    buf.write_char(source[i].to_int().unsafe_to_char())
    i += 1
  }
  buf.to_string()
}

///|
fn expand_template(
  template : String,
  page_number : Int32,
  total_pages : Int32,
) -> String {
  let with_page = replace_token(template, "{PAGE}", page_number.to_string())
  replace_token(with_page, "{NUMPAGES}", total_pages.to_string())
}

///|
fn shape_header_or_footer(
  template : String,
  style : @text.TextStyle,
  kind : PlacedLineKind,
  page_number : Int32,
  total_pages : Int32,
  margin_left : Double,
  start_y : Double,
  content_width : Double,
  env : @fonts.LayoutFontEnv,
  deps : DepAccumulator,
) -> ReadOnlyArray[PlacedLine] raise @base.CoreError {
  if template.is_empty() {
    return []
  }
  let text = expand_template(template, page_number, total_pages)
  let shaped = @text.shape_and_break_paragraph(text, style, content_width, env)
  deps.add(make_style_dep(shaped, style, env))
  let out : Array[PlacedLine] = []
  let mut y = start_y
  let zero_id = @base.NodeId::new(0UL)
  for line in shaped.lines {
    out.push({
      block_id: zero_id,
      x: margin_left,
      y,
      width: line.width,
      height: line.height,
      line,
      kind,
    })
    y += line.height
  }
  ReadOnlyArray::from_array(out)
}

///|
fn header_start_y(spec : SectionLayoutSpec) -> Double {
  if spec.margin_top >= 24.0 {
    spec.margin_top * 0.25
  } else {
    0.0
  }
}

///|
fn footer_start_y(spec : SectionLayoutSpec) -> Double {
  let y = spec.page_height - spec.margin_bottom * 0.75
  if y >= 0.0 {
    y
  } else {
    0.0
  }
}

///|
fn shape_cached(
  cache : Map[ShapeCacheKey, CachedShape],
  block_id : @base.NodeId,
  kind_tag : Int32,
  row_id : UInt64,
  item_id : UInt64,
  text : String,
  style : @text.TextStyle,
  revision : UInt64,
  width : Double,
  first_line_indent : Double,
  env : @fonts.LayoutFontEnv,
  check_env : Bool,
) -> (CachedShape, Bool) raise @base.CoreError {
  let safe_width = if width > 12.0 { width } else { 12.0 }
  let key : ShapeCacheKey = {
    block_id,
    kind_tag,
    row_id,
    item_id,
    width_bits: safe_width.reinterpret_as_uint64(),
    indent_bits: first_line_indent.reinterpret_as_uint64(),
  }
  if cache.get(key) is Some(existing) {
    if existing.revision == revision &&
      existing.text == text &&
      existing.style == style &&
      (!check_env || cached_shape_env_valid(existing, env)) {
      return (existing, false)
    }
  }
  let para = @text.shape_and_break_paragraph(
    text,
    style,
    safe_width,
    env,
    first_line_indent~,
  )
  let entry : CachedShape = {
    text,
    style,
    revision,
    paragraph: para,
    style_dep: make_style_dep(para, style, env),
    env_primary_family: env.primary_family,
    env_fallback_families: env.fallback_families,
    env_language: env.language,
    env_compat_mode: env.compat_mode,
    env_shaping_flags: env.shaping_flags,
  }
  cache[key] = entry
  (entry, true)
}

///|
fn patch_page_numpages(
  page : PageLayout,
  spec : SectionLayoutSpec,
  total_pages : Int32,
  env : @fonts.LayoutFontEnv,
) -> PageLayout raise @base.CoreError {
  if !page.uses_numpages || page.numpages_rendered == total_pages {
    return page
  }
  let is_even = page.page_number % 2 == 0
  let margin_l = spec.margin_left(is_even)
  let content_w = spec.content_width(is_even)
  let deps = DepAccumulator::new()
  for existing_dep in page.style_deps {
    deps.add(existing_dep)
  }
  let header_lines = shape_header_or_footer(
    spec.header_template,
    spec.header_style,
    Header,
    page.page_number,
    total_pages,
    margin_l,
    header_start_y(spec),
    content_w,
    env,
    deps,
  )
  let footer_lines = shape_header_or_footer(
    spec.footer_template,
    spec.footer_style,
    Footer,
    page.page_number,
    total_pages,
    margin_l,
    footer_start_y(spec),
    content_w,
    env,
    deps,
  )
  let (used_faces, missed_cps, family_hints, style_deps) = deps.finalize()
  {
    ..page,
    header_lines,
    footer_lines,
    used_faces,
    missed_codepoints: missed_cps,
    family_hints,
    style_deps,
    numpages_rendered: total_pages,
  }
}
