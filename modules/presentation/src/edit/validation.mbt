///|
/// Pure validation and deterministic digest helpers for presentation transactions.

///|
fn is_high_surrogate(cu : UInt16) -> Bool {
  cu >= 0xd800 && cu <= 0xdbff
}

///|
fn is_low_surrogate(cu : UInt16) -> Bool {
  cu >= 0xdc00 && cu <= 0xdfff
}

///|
fn is_valid_xml_scalar(code : Int32) -> Bool {
  code == 0x09 ||
  code == 0x0a ||
  code == 0x0d ||
  (code >= 0x20 && code <= 0xd7ff) ||
  (code >= 0xe000 && code <= 0xfffd) ||
  (code >= 0x10000 && code <= 0x10ffff)
}

///|
/// Return whether `text` contains only valid XML 1.0 scalars and well-formed UTF-16 pairs.
pub fn is_valid_xml_text(text : String) -> Bool {
  let len = text.length()
  let mut i = 0
  while i < len {
    let cu = text[i]
    if is_high_surrogate(cu) {
      if i + 1 >= len || !is_low_surrogate(text[i + 1]) {
        return false
      }
      let hi = cu.to_int() - 0xd800
      let lo = text[i + 1].to_int() - 0xdc00
      let scalar = 0x10000 + (hi << 10) + lo
      if !is_valid_xml_scalar(scalar) {
        return false
      }
      i += 2
    } else if is_low_surrogate(cu) {
      return false
    } else {
      if !is_valid_xml_scalar(cu.to_int()) {
        return false
      }
      i += 1
    }
  }
  true
}

///|
fn is_standard_theme_slot(canonical_slot : String) -> Bool {
  match canonical_slot {
    "dk1"
    | "lt1"
    | "dk2"
    | "lt2"
    | "accent1"
    | "accent2"
    | "accent3"
    | "accent4"
    | "accent5"
    | "accent6"
    | "hlink"
    | "folHlink" => true
    _ => false
  }
}

///|
fn validate_theme_slot(slot : String) -> String raise @base.CoreError {
  let canonical = @model.canonical_theme_slot(slot)
  guard is_standard_theme_slot(canonical) else {
    raise @base.InvalidTarget(reason="invalid theme color slot: '\{slot}'")
  }
  canonical
}

///|
fn validate_paragraphs(
  paragraphs : ReadOnlyArray[String],
) -> Unit raise @base.CoreError {
  for p in paragraphs {
    guard is_valid_xml_text(p) else {
      raise @base.InvalidTarget(
        reason="shape text contains invalid XML 1.0 or UTF-16 characters",
      )
    }
  }
}

///|
fn checked_add_bytes(
  total : Int32,
  delta : Int32,
  budget : @base.Budget,
) -> Int32 raise @base.CoreError {
  if total > 0x7fffffff - delta {
    raise @base.BudgetExceeded(
      kind="bytes",
      actual=0x7fffffff,
      limit=budget.max_bytes(),
    )
  }
  total + delta
}

///|
fn paragraphs_bytes_delta(
  paragraphs : ReadOnlyArray[String],
  budget : @base.Budget,
) -> Int32 raise @base.CoreError {
  let mut total = 0
  for p in paragraphs {
    if p.length() > 0x3fffffff {
      raise @base.BudgetExceeded(
        kind="bytes",
        actual=0x7fffffff,
        limit=budget.max_bytes(),
      )
    }
    total = checked_add_bytes(total, p.length() * 2, budget)
  }
  total
}

///|
priv struct DigestHasher {
  mut h1 : UInt64
  mut h2 : UInt64
}

///|
fn DigestHasher::new() -> DigestHasher {
  { h1: 0xcbf29ce484222325UL, h2: 0x100000001b3UL ^ 0x9e3779b97f4a7c15UL, }
}

///|
fn DigestHasher::write_byte(self : DigestHasher, b : UInt64) -> Unit {
  self.h1 = (self.h1 ^ b) * 0x100000001b3UL
  self.h2 = (self.h2 ^ (b + 0x51UL)) * 0x100000001f3UL
}

///|
fn DigestHasher::write_u32(self : DigestHasher, v : UInt32) -> Unit {
  for shift in [0, 8, 16, 24] {
    self.write_byte(((v >> shift) & 0xffU).to_uint64())
  }
}

///|
fn DigestHasher::write_u64(self : DigestHasher, v : UInt64) -> Unit {
  for shift in [0, 8, 16, 24, 32, 40, 48, 56] {
    self.write_byte((v >> shift) & 0xffUL)
  }
}

///|
fn DigestHasher::write_int(self : DigestHasher, v : Int32) -> Unit {
  self.write_u64(v.reinterpret_as_uint().to_uint64())
}

///|
fn DigestHasher::write_bool(self : DigestHasher, v : Bool) -> Unit {
  self.write_byte(if v { 1UL } else { 0UL })
}

///|
fn DigestHasher::write_string(self : DigestHasher, s : String) -> Unit {
  self.write_int(s.length())
  for i in 0..<s.length() {
    let cu = s[i].to_uint64()
    self.write_byte(cu & 0xffUL)
    self.write_byte((cu >> 8) & 0xffUL)
  }
}

///|
fn DigestHasher::write_bytes(self : DigestHasher, b : Bytes) -> Unit {
  self.write_int(b.length())
  for i in 0..<b.length() {
    self.write_byte(b[i].to_uint64())
  }
}

///|
fn DigestHasher::write_color(
  self : DigestHasher,
  c : @model.ShapeColor,
) -> Unit {
  match c {
    @model.Rgb(r~, g~, b~, a~) => {
      self.write_int(1)
      self.write_byte(r.to_uint64())
      self.write_byte(g.to_uint64())
      self.write_byte(b.to_uint64())
      self.write_byte(a.to_uint64())
    }
    @model.ThemeScheme(slot~) => {
      self.write_int(2)
      self.write_string(slot)
    }
  }
}

///|
fn require_unique_shape(
  data : @model.SlideData,
  slide_id : @base.NodeId,
  shape_id : UInt32,
) -> @model.ShapeModel raise @base.CoreError {
  let count = data.count_shape_id(shape_id)
  if count == 0 {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} not found on slide \{slide_id.value()}",
    )
  }
  if count > 1 {
    raise @base.InvalidTarget(
      reason="ambiguous duplicate shape id \{shape_id} on slide \{slide_id.value()}",
    )
  }
  data.shape_by_id(shape_id).unwrap()
}

///|
fn check_shape_not_mce_fallback(
  shape : @model.ShapeModel,
  op_label : String,
) -> Unit raise @base.CoreError {
  if shape.has_mce_fallback {
    raise @base.UnsupportedConstruct(
      reason="cannot \{op_label} shape \{shape.shape_id} inside mc:Choice with mc:Fallback sibling",
    )
  }
}

///|
fn DigestHasher::write_picture_style(
  self : DigestHasher,
  style : @model.PictureStyle,
) -> Unit {
  self.write_int(style.crop_l)
  self.write_int(style.crop_t)
  self.write_int(style.crop_r)
  self.write_int(style.crop_b)
  self.write_int(style.opacity_pct)
}

///|
fn DigestHasher::write_opt_string(self : DigestHasher, s : String?) -> Unit {
  match s {
    Some(v) => {
      self.write_bool(true)
      self.write_string(v)
    }
    None => self.write_bool(false)
  }
}

///|
fn DigestHasher::write_opt_double(self : DigestHasher, v : Double?) -> Unit {
  match v {
    Some(n) => {
      self.write_bool(true)
      self.write_u64(n.reinterpret_as_uint64())
    }
    None => self.write_bool(false)
  }
}

///|
fn DigestHasher::write_chart_cache(
  self : DigestHasher,
  cache : @model.ChartCacheData,
) -> Unit {
  self.write_string(cache.title)
  self.write_string(cache.chart_type)
  self.write_int(cache.categories.length())
  for cat in cache.categories {
    self.write_opt_string(cat)
  }
  self.write_int(cache.series.length())
  for ser in cache.series {
    self.write_string(ser.name)
    self.write_string(ser.formula_ref)
    self.write_string(ser.plot_type)
    self.write_int(ser.values.length())
    for v in ser.values {
      self.write_opt_double(v)
    }
    self.write_int(ser.x_values.length())
    for x in ser.x_values {
      self.write_opt_double(x)
    }
    match ser.color {
      Some(c) => {
        self.write_bool(true)
        self.write_color(c)
      }
      None => self.write_bool(false)
    }
  }
}

///|
fn hex_u64(v : UInt64) -> String {
  let buf = StringBuilder()
  let mut shift = 60
  while shift >= 0 {
    let n = ((v >> shift) & 0xfUL).to_int()
    let ch = if n < 10 {
      ('0'.to_int() + n).unsafe_to_char()
    } else {
      ('a'.to_int() + (n - 10)).unsafe_to_char()
    }
    buf.write_char(ch)
    shift -= 4
  }
  buf.to_string()
}

///|
fn DigestHasher::finish(self : DigestHasher) -> String {
  hex_u64(self.h1) + hex_u64(self.h2)
}

///|
fn compute_initial_state_digest(state : @model.PresentationState) -> String {
  let h = DigestHasher::new()
  h.write_string("pptx-init-v1")
  h.write_bool(state.is_signed())
  h.write_u64(state.slide_width_emu().reinterpret_as_uint64())
  h.write_u64(state.slide_height_emu().reinterpret_as_uint64())
  let theme = state.theme()
  h.write_string(theme.part_path)
  h.write_string(theme.major_font)
  h.write_string(theme.minor_font)
  h.write_int(theme.colors.length())
  for entry in theme.colors {
    h.write_string(entry.0)
    h.write_byte(entry.1.to_uint64())
    h.write_byte(entry.2.to_uint64())
    h.write_byte(entry.3.to_uint64())
  }
  let slides = state.to_array()
  h.write_int(slides.length())
  for slot in slides {
    h.write_u64(slot.slide_id.value())
    h.write_string(slot.part_path)
    h.write_string(slot.rel_id)
  }
  h.finish()
}
