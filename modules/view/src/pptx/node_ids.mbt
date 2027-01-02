///|
/// Constants, EMU-to-point conversion, theme color resolution, deterministic
/// node IDs, font-environment cache signatures, and budget guards for PPTX
/// single-slide scene projection.

///|
let emu_per_point : Double = 12700.0

///|
let sub_kind_slide_chrome : UInt64 = 0UL

///|
let sub_kind_shape_fill : UInt64 = 1UL

///|
let sub_kind_shape_stroke : UInt64 = 2UL

///|
let sub_kind_text_glyphs : UInt64 = 3UL

///|
let sub_kind_chart_frame_fill : UInt64 = 4UL

///|
let sub_kind_chart_frame_stroke : UInt64 = 5UL

///|
let sub_kind_chart_title : UInt64 = 6UL

///|
let sub_kind_chart_axis : UInt64 = 7UL

///|
let sub_kind_chart_bar : UInt64 = 8UL

///|
let sub_kind_chart_label : UInt64 = 9UL

///|
let sub_kind_table_cell_fill : UInt64 = 10UL

///|
let sub_kind_table_cell_stroke : UInt64 = 11UL

///|
let sub_kind_table_cell_text : UInt64 = 12UL

///|
let sub_kind_pic_style : UInt64 = 13UL

///|
let max_table_dim_1024 : Int32 = 1024

///|
let max_table_text_dim : Int32 = 256

///|
let max_table_text_runs : Int32 = 16

///|
let max_slide_index_bits : Int32 = 0xFFFFF

///|
let max_shape_ordinal_bits : Int32 = 0xFFFFF

///|
let max_sub_slot : Int32 = 0xFFFFF

///|
let max_para_or_run_slot : Int32 = 1024

///|
let max_chart_series_or_point : Int32 = 1024

///|
let pptx_slide_bg : @scene.Rgba8 = {
  r: b'\xFF',
  g: b'\xFF',
  b: b'\xFF',
  a: b'\xFF',
}

///|
let pptx_slide_border : @scene.Rgba8 = {
  r: b'\xD0',
  g: b'\xD5',
  b: b'\xDD',
  a: b'\xFF',
}

///|
let pptx_default_text : @scene.Rgba8 = {
  r: b'\x10',
  g: b'\x18',
  b: b'\x28',
  a: b'\xFF',
}

///|
let pptx_pic_fill : @scene.Rgba8 = {
  r: b'\xEE',
  g: b'\xF2',
  b: b'\xF6',
  a: b'\xFF',
}

///|
let pptx_pic_stroke : @scene.Rgba8 = {
  r: b'\x98',
  g: b'\xA2',
  b: b'\xB3',
  a: b'\xFF',
}

///|
let pptx_smartart_fill : @scene.Rgba8 = {
  r: b'\xEE',
  g: b'\xF4',
  b: b'\xFF',
  a: b'\xFF',
}

///|
let pptx_smartart_stroke : @scene.Rgba8 = {
  r: b'\x61',
  g: b'\x72',
  b: b'\xF3',
  a: b'\xFF',
}

///|
let pptx_chart_bg : @scene.Rgba8 = {
  r: b'\xFF',
  g: b'\xFF',
  b: b'\xFF',
  a: b'\xFF',
}

///|
let pptx_chart_border : @scene.Rgba8 = {
  r: b'\xCB',
  g: b'\xD5',
  b: b'\xE1',
  a: b'\xFF',
}

///|
let pptx_axis_color : @scene.Rgba8 = {
  r: b'\x47',
  g: b'\x54',
  b: b'\x67',
  a: b'\xFF',
}

///|
/// Styling and padding specification for projecting one PPTX slide.
#derive(Eq, Debug)
pub(all) struct PptxSlideViewSpec {
  text_style : @text.TextStyle
  title_style : @text.TextStyle
  label_style : @text.TextStyle
  shape_padding_pt : Double
  chart_padding_pt : Double
}

///|
pub fn PptxSlideViewSpec::default() -> PptxSlideViewSpec {
  let base = @text.TextStyle::default()
  let title_style = { ..base, font_size_pt: 14.0, weight: 700, }
  let label_style = { ..base, font_size_pt: 9.0, }
  {
    text_style: base,
    title_style,
    label_style,
    shape_padding_pt: 6.0,
    chart_padding_pt: 12.0,
  }
}

///|
fn emu_to_pt(value_emu : Int64) -> Double {
  value_emu.to_double() / emu_per_point
}

///|
fn bounds_to_rect(b : @pmodel.ShapeBoundsEmu) -> Result[@scene.Rect, String] {
  let rect : @scene.Rect = {
    x: emu_to_pt(b.x),
    y: emu_to_pt(b.y),
    w: emu_to_pt(b.cx),
    h: emu_to_pt(b.cy),
  }
  if !rect.is_finite() || rect.w < 0.0 || rect.h < 0.0 {
    return Err("invalid_shape_bounds")
  }
  Ok(rect)
}

///|
fn default_theme_slot_color(
  slot : String,
  fallback : @scene.Rgba8,
) -> @scene.Rgba8 {
  match @pmodel.canonical_theme_slot(slot) {
    "dk1" => @scene.Rgba8::new(b'\x10', b'\x18', b'\x28', b'\xFF')
    "lt1" => @scene.Rgba8::new(b'\xFF', b'\xFF', b'\xFF', b'\xFF')
    "dk2" => @scene.Rgba8::new(b'\x34', b'\x40', b'\x54', b'\xFF')
    "lt2" => @scene.Rgba8::new(b'\xF2', b'\xF4', b'\xF7', b'\xFF')
    "accent1" => @scene.Rgba8::new(b'\x25', b'\x63', b'\xEB', b'\xFF')
    "accent2" => @scene.Rgba8::new(b'\xDC', b'\x26', b'\x26', b'\xFF')
    "accent3" => @scene.Rgba8::new(b'\x16', b'\xA3', b'\x4A', b'\xFF')
    "accent4" => @scene.Rgba8::new(b'\x93', b'\x33', b'\xEA', b'\xFF')
    "accent5" => @scene.Rgba8::new(b'\xEA', b'\x58', b'\x0C', b'\xFF')
    "accent6" => @scene.Rgba8::new(b'\x08', b'\x91', b'\xB2', b'\xFF')
    _ => fallback
  }
}

///|
fn resolve_shape_color(
  theme : @pmodel.ThemeModel,
  color : @pmodel.ShapeColor,
  fallback : @scene.Rgba8,
) -> @scene.Rgba8 {
  match theme.resolve_color(color) {
    Some((r, g, b, a)) => @scene.Rgba8::new(r, g, b, a)
    None =>
      match color {
        @pmodel.ThemeScheme(slot~) => default_theme_slot_color(slot, fallback)
        @pmodel.Rgb(r~, g~, b~, a~) => @scene.Rgba8::new(r, g, b, a)
      }
  }
}

///|
fn default_accent_slot(series_idx : Int32) -> String {
  match series_idx % 6 {
    0 => "accent1"
    1 => "accent2"
    2 => "accent3"
    3 => "accent4"
    4 => "accent5"
    _ => "accent6"
  }
}

///|
fn default_series_color(series_idx : Int32) -> @scene.Rgba8 {
  default_theme_slot_color(default_accent_slot(series_idx), pptx_axis_color)
}

///|
fn slide_region_id(slide_index : Int32) -> UInt64 {
  slide_index.to_uint64() + 1UL
}

///|
fn check_slide_index(slide_index : Int32) -> Result[Unit, String] {
  if slide_index < 0 || slide_index > max_slide_index_bits {
    return Err("slide_index_out_of_range: \{slide_index}")
  }
  Ok(())
}

///|
fn make_slide_chrome_node_id(
  slide_index : Int32,
  sub_slot : Int32,
) -> Result[UInt64, String] {
  match check_slide_index(slide_index) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if sub_slot < 0 || sub_slot > max_sub_slot {
    return Err("node_sub_slot_out_of_range: \{sub_slot}")
  }
  Ok(
    (sub_kind_slide_chrome << 60) |
    (slide_index.to_uint64() << 40) |
    sub_slot.to_uint64(),
  )
}

///|
/// Bit layout (64 bits, collision-free across full 32-bit and duplicate `cNvPr/@id`):
/// - bits 60..63 (4 bits): `sub_kind` (0..15)
/// - bits 40..59 (20 bits): `slide_index` (0..1,048,575)
/// - bits 20..39 (20 bits): `shape_ordinal` (0..1,048,575)
/// - bits 0..19 (20 bits): `sub_slot` (0..1,048,575)
fn make_shape_node_id(
  sub_kind : UInt64,
  slide_index : Int32,
  shape_ordinal : Int32,
  sub_slot : Int32,
) -> Result[UInt64, String] {
  match check_slide_index(slide_index) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if shape_ordinal < 0 || shape_ordinal > max_shape_ordinal_bits {
    return Err("shape_ordinal_out_of_range: \{shape_ordinal}")
  }
  if sub_slot < 0 || sub_slot > max_sub_slot {
    return Err("node_sub_slot_out_of_range: \{sub_slot}")
  }
  let id = ((sub_kind & 0xFUL) << 60) |
    (slide_index.to_uint64() << 40) |
    (shape_ordinal.to_uint64() << 20) |
    sub_slot.to_uint64()
  Ok(id)
}

///|
fn make_text_run_node_id(
  sub_kind : UInt64,
  slide_index : Int32,
  shape_ordinal : Int32,
  para_idx : Int32,
  run_idx : Int32,
) -> Result[UInt64, String] {
  if para_idx < 0 ||
    para_idx >= max_para_or_run_slot ||
    run_idx < 0 ||
    run_idx >= max_para_or_run_slot {
    return Err("shape_text_node_id_overflow: para=\{para_idx}, run=\{run_idx}")
  }
  let sub_slot = (para_idx << 10) | run_idx
  make_shape_node_id(sub_kind, slide_index, shape_ordinal, sub_slot)
}

///|
fn make_chart_bar_node_id(
  slide_index : Int32,
  shape_ordinal : Int32,
  series_idx : Int32,
  point_idx : Int32,
) -> Result[UInt64, String] {
  if series_idx < 0 ||
    series_idx >= max_chart_series_or_point ||
    point_idx < 0 ||
    point_idx >= max_chart_series_or_point {
    return Err(
      "chart_bar_node_id_overflow: series=\{series_idx}, point=\{point_idx}",
    )
  }
  let sub_slot = (series_idx << 10) | point_idx
  make_shape_node_id(sub_kind_chart_bar, slide_index, shape_ordinal, sub_slot)
}

///|
fn make_table_cell_node_id(
  sub_kind : UInt64,
  slide_index : Int32,
  shape_ordinal : Int32,
  row_idx : Int32,
  col_idx : Int32,
) -> Result[UInt64, String] {
  if row_idx < 0 ||
    row_idx >= max_table_dim_1024 ||
    col_idx < 0 ||
    col_idx >= max_table_dim_1024 {
    return Err("table_cell_node_id_overflow: row=\{row_idx}, col=\{col_idx}")
  }
  let sub_slot = (row_idx << 10) | col_idx
  make_shape_node_id(sub_kind, slide_index, shape_ordinal, sub_slot)
}

///|
fn make_table_cell_text_node_id(
  slide_index : Int32,
  shape_ordinal : Int32,
  row_idx : Int32,
  col_idx : Int32,
  run_slot : Int32,
) -> Result[UInt64, String] {
  if row_idx < 0 ||
    row_idx >= max_table_text_dim ||
    col_idx < 0 ||
    col_idx >= max_table_text_dim ||
    run_slot < 0 ||
    run_slot >= max_table_text_runs {
    return Err(
      "table_cell_text_node_id_overflow: row=\{row_idx}, col=\{col_idx}, run=\{run_slot}",
    )
  }
  let sub_slot = (row_idx << 12) | (col_idx << 4) | run_slot
  make_shape_node_id(
    sub_kind_table_cell_text, slide_index, shape_ordinal, sub_slot,
  )
}

///|
fn node_shape_ordinal(node_id : UInt64) -> Int32? {
  let sub_kind = (node_id >> 60) & 0xFUL
  if sub_kind == sub_kind_slide_chrome {
    None
  } else {
    Some(((node_id >> 20) & 0xFFFFFUL).to_int())
  }
}

///|
fn insert_unique_node(
  nodes : Map[UInt64, @scene.DrawNode],
  resources : Map[@scene.ResourceRef, Bool],
  node : @scene.DrawNode,
) -> Result[Unit, String] {
  if nodes.contains(node.id) {
    return Err("node_id_collision: \{node.id}")
  }
  nodes[node.id] = node
  for r in node.resource_refs {
    resources[r] = true
  }
  Ok(())
}

///|
priv struct PrimaryFaceSig {
  face_id : UInt64
  version : UInt64
  units_per_em : Int32
  ascent : Int32
  descent : Int32
  line_gap : Int32
}

///|
impl Eq for PrimaryFaceSig with fn equal(self, other) {
  self.face_id == other.face_id &&
  self.version == other.version &&
  self.units_per_em == other.units_per_em &&
  self.ascent == other.ascent &&
  self.descent == other.descent &&
  self.line_gap == other.line_gap
}

///|
fn capture_primary_face_sig(
  font_env : @fonts.LayoutFontEnv,
  style : @text.TextStyle,
) -> PrimaryFaceSig? {
  match
    font_env.primary_face_metrics(
      preferred_family=style.font_family,
      weight=style.weight,
      italic=style.italic,
    ) {
    Some(f) =>
      Some({
        face_id: f.face_id,
        version: f.version,
        units_per_em: f.units_per_em,
        ascent: f.ascent,
        descent: f.descent,
        line_gap: f.line_gap,
      })
    None => None
  }
}

///|
priv struct StyleFontSig {
  style : @text.TextStyle
  primary_face : PrimaryFaceSig?
  used_faces : ReadOnlyArray[@fonts.FontFaceRef]
  missed_codepoints : ReadOnlyArray[UInt32]
}

///|
priv struct PptxFontEnvSignature {
  primary_family : String
  fallback_families : ReadOnlyArray[String]
  language : String
  compat_mode : String
  shaping_flags : UInt32
  text_sig : StyleFontSig
  title_sig : StyleFontSig
  label_sig : StyleFontSig
}

///|
fn collect_style_sig(
  font_env : @fonts.LayoutFontEnv,
  style : @text.TextStyle,
  used_faces_map : Map[@fonts.FontFaceRef, Bool],
  missed_cps_map : Map[UInt32, Bool],
) -> StyleFontSig {
  let used_faces : Array[@fonts.FontFaceRef] = Array(
    capacity=used_faces_map.length(),
  )
  used_faces_map.each((r, _) => used_faces.push(r))
  let missed_codepoints : Array[UInt32] = Array(
    capacity=missed_cps_map.length(),
  )
  missed_cps_map.each((cp, _) => missed_codepoints.push(cp))
  {
    style,
    primary_face: capture_primary_face_sig(font_env, style),
    used_faces: ReadOnlyArray::from_array(used_faces),
    missed_codepoints: ReadOnlyArray::from_array(missed_codepoints),
  }
}

///|
fn StyleFontSig::matches(
  self : StyleFontSig,
  style : @text.TextStyle,
  font_env : @fonts.LayoutFontEnv,
  language : String,
  compat_mode : String,
  shaping_flags : UInt32,
) -> Bool {
  self.style == style &&
  self.primary_face == capture_primary_face_sig(font_env, style) &&
  font_env.dependency_still_valid(
    self.used_faces,
    self.missed_codepoints,
    style.font_family,
    weight=style.weight,
    italic=style.italic,
    expected_language=language,
    expected_compat_mode=compat_mode,
    expected_shaping_flags=shaping_flags,
  )
}

///|
fn PptxFontEnvSignature::matches(
  self : PptxFontEnvSignature,
  spec : PptxSlideViewSpec,
  font_env : @fonts.LayoutFontEnv,
) -> Bool {
  self.primary_family == font_env.primary_family &&
  self.fallback_families == font_env.fallback_families &&
  self.language == font_env.language &&
  self.compat_mode == font_env.compat_mode &&
  self.shaping_flags == font_env.shaping_flags &&
  self.text_sig.matches(
    spec.text_style,
    font_env,
    self.language,
    self.compat_mode,
    self.shaping_flags,
  ) &&
  self.title_sig.matches(
    spec.title_style,
    font_env,
    self.language,
    self.compat_mode,
    self.shaping_flags,
  ) &&
  self.label_sig.matches(
    spec.label_style,
    font_env,
    self.language,
    self.compat_mode,
    self.shaping_flags,
  )
}

///|
fn check_window_budget(
  window : @scene.WindowedScene,
  budget : @scene.WindowBudget,
) -> Result[Unit, String] {
  if budget.max_resident_nodes > 0 &&
    window.nodes.length() > budget.max_resident_nodes {
    return Err(
      "window_over_budget: nodes=\{window.nodes.length()}/\{budget.max_resident_nodes}",
    )
  }
  if budget.max_resident_resources > 0 &&
    window.required_resources.length() > budget.max_resident_resources {
    return Err(
      "window_over_budget: resources=\{window.required_resources.length()}/\{budget.max_resident_resources}",
    )
  }
  if budget.max_resident_bytes > 0 &&
    window.estimated_bytes > budget.max_resident_bytes {
    return Err(
      "window_over_budget: bytes=\{window.estimated_bytes}/\{budget.max_resident_bytes}",
    )
  }
  Ok(())
}

///|
fn transform_overlays(
  overlays : ReadOnlyArray[@scene.OverlayItem],
  viewport : @scene.ViewportSpec,
) -> Result[ReadOnlyArray[@scene.OverlayItem], String] {
  if overlays.length() > @scene.MAX_OVERLAYS {
    return Err(
      "overlays_over_limit: count=\{overlays.length()}/\{@scene.MAX_OVERLAYS}",
    )
  }
  let screen_overlays : Array[@scene.OverlayItem] = Array(
    capacity=overlays.length(),
  )
  for ov in overlays {
    let transformed = ov.transform_by_viewport(viewport)
    if !transformed.is_finite() {
      return Err("non_finite_overlay")
    }
    screen_overlays.push(transformed)
  }
  Ok(ReadOnlyArray::from_array(screen_overlays))
}
