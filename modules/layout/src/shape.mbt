///|
fn font_covers_char(face : Font, painted : Char) -> Bool raise @failure.Failure {
  let mapped = face.font.glyph_for_codepoint(painted.to_uint())
  // HarfBuzz uses the selected face's space when its NBSP glyph is absent.
  let mapped = if painted == '\u00a0' && mapped is Ok(None | Some(0U)) {
    face.font.glyph_for_codepoint(32U)
  } else {
    mapped
  }
  match mapped {
    Ok(Some(glyph)) => glyph != 0U
    Err(_) => @failure.reject("malformed-font", "Font character mapping failed")
    Ok(None) => false
  }
}

///|
fn font_covers_variation_pair(
  face : Font,
  base : UInt32,
  selector : UInt32,
) -> Bool {
  match face.font.variation_glyph_for(base, selector) {
    Ok((true, Some(glyph))) => glyph != 0U
    Ok((true, None)) => true
    _ => false
  }
}

///|
fn TextProbe::pick_cluster_font(
  self : TextProbe,
  chars : Array[Char],
  c_start : Int32,
  c_end : Int32,
  cluster_offset : Int32,
  primary : Int32,
  caps : Bool,
  diagnostics : Array[GlyphDiagnostic],
) -> Int32 raise @failure.Failure {
  let base_cps : Array[Char] = []
  let vs_pairs : Array[(UInt32, UInt32)] = []
  let mut has_zwj = false
  let mut prev_base : UInt32? = None
  for i in c_start..<c_end {
    let ch = chars[i]
    let u = ch.to_uint()
    if bidi_control(u) {
      continue
    }
    if u == 0x200DU {
      has_zwj = true
      continue
    }
    if u == 0x200CU {
      continue
    }
    if @unicode.is_variation_selector(u) {
      if prev_base is Some(base) {
        vs_pairs.push((base, u))
      }
      continue
    }
    let painted = if caps { capital_char(ch) } else { ch }
    base_cps.push(painted)
    prev_base = Some(painted.to_uint())
  }
  if base_cps.is_empty() {
    return primary
  }
  let mut first_all_base : Int32? = None
  let mut best_font : Int32 = 0
  let mut best_count : Int32 = 0
  let mut best_missing : Char = base_cps[0]
  for step in 0..<self.fonts.length() {
    let index = if step == 0 {
      primary
    } else if step <= primary {
      step - 1
    } else {
      step
    }
    let face = self.fonts[index]
    if index != primary && face.source_scoped {
      continue
    }
    let mut covered = 0
    let mut first_missing : Char? = None
    for cp in base_cps {
      if font_covers_char(face, cp) {
        covered += 1
      } else if first_missing is None {
        first_missing = Some(cp)
      }
    }
    if covered == base_cps.length() {
      let vs_ok = vs_pairs
        .iter()
        .all(pair => font_covers_variation_pair(face, pair.0, pair.1))
      let zwj_ok = !has_zwj ||
        font_covers_char(face, '\u200d') ||
        (match face.font.gsub() {
          Ok(Some(_)) => true
          _ => false
        })
      if vs_ok && zwj_ok {
        return index
      }
      if first_all_base is None {
        first_all_base = Some(index)
      }
    } else if covered > best_count {
      best_count = covered
      best_font = index
      best_missing = first_missing.unwrap_or(base_cps[0])
    }
  }
  if first_all_base is Some(index) {
    return index
  }
  diagnostics.push({
    code: "missing-glyph",
    cluster: cluster_offset,
    codepoint: best_missing.to_int(),
  })
  if best_count > 0 {
    best_font
  } else {
    0
  }
}

///|

///|
fn shape_run_language(language : String) -> String {
  if language.is_empty() {
    "und"
  } else {
    language
  }
}

///|
/// Map a BCP-47 language tag to an OpenType LanguageSystemTag where known.
pub fn resolve_shape_language(language : String) -> String {
  if language.is_empty() {
    return "und"
  }
  let normalized = language.replace_all(old="_", new="-").to_lower()
  if normalized == "zh-hans" ||
    normalized.has_prefix("zh-hans-") ||
    normalized == "zh-cn" ||
    normalized.has_prefix("zh-cn-") ||
    normalized == "zh-sg" ||
    normalized.has_prefix("zh-sg-") {
    return "ZHS"
  }
  if normalized == "zh-hant" ||
    normalized.has_prefix("zh-hant-") ||
    normalized == "zh-tw" ||
    normalized.has_prefix("zh-tw-") ||
    normalized == "zh-hk" ||
    normalized.has_prefix("zh-hk-") ||
    normalized == "zh-mo" ||
    normalized.has_prefix("zh-mo-") {
    return "ZHT"
  }
  let primary = normalized
    .split("-")
    .next()
    .map(v => v.to_owned())
    .unwrap_or(normalized)
  match primary {
    "tr" => "TRK"
    "ja" => "JAN"
    "ko" => "KOR"
    "vi" => "VIT"
    "ar" => "ARA"
    "he" | "iw" => "IWR"
    "sr" => "SRB"
    "bg" => "BGR"
    "ru" => "RUS"
    "de" => "DEU"
    "fr" => "FRA"
    "en" => "ENG"
    "und" => "und"
    _ => language
  }
}

///|
priv struct Run {
  start : Int32
  end : Int32
  font : Int32
  level : Int32
  script : @common.Script
}

///|
struct MeasuredShape {
  text : String
  size : Double
  language : String
  start : Int32
  end : Int32
  font : Int32
  level : Int32
  script : @common.Script
  context : Array[Char]
  context_start : Int32
  tracking : Double
  kerning : String
  ligatures : Bool
  caps : Bool
  buffer : @buffer.Buffer
}

///|
pub fn TextProbe::shape(
  self : TextProbe,
  text : String,
  size : Double,
  language : String,
  primary~ : Int32 = 0,
  base~ : Int32 = -1,
  kerning~ : String = "all",
) -> ShapeBatch raise @failure.Failure {
  self.check()
  guard ["all", "words", "none"].contains(kerning) else {
    @failure.reject("invalid-style", "Unknown kerning mode")
  }
  guard text.length() <= ParagraphTextUnits else {
    @failure.reject("limit-exceeded", "Text probe input exceeds budget")
  }
  guard base >= -1 && base <= 125 else {
    @failure.reject("invalid-operation", "Invalid bidi base level")
  }
  let paragraph = if base < 0 {
    @bidi.process(text)
  } else {
    @bidi.process(
      text,
      direction=if base % 2 == 0 { @bidi.LTR } else { @bidi.RTL },
    )
  }
  self.shape_paragraph(
    text,
    size,
    language,
    primary,
    bidi_controls(paragraph),
    geometry=true,
    kerning~,
  )
}

///|
fn TextProbe::shape_paragraph(
  self : TextProbe,
  text : String,
  size : Double,
  language : String,
  primary : Int32,
  paragraph : @bidi.BidiParagraph,
  geometry~ : Bool,
  caret_units? : Double,
  spacing~ : Map[Int32, Double] = Map([]),
  typography? : EastAsianTypography,
  advances? : (Array[(Double, Double)], Int32),
  context? : (Array[Char], Int32),
  tracking~ : Double = 0,
  kerning~ : String = "all",
  ligatures~ : Bool = true,
  caps~ : Bool = false,
  cell~ : Bool = false,
) -> ShapeBatch raise @failure.Failure {
  self.check()
  // Spreadsheet fragments omit optional typography while retaining required script shaping.
  let kerning = if cell { "none" } else { kerning }
  let ligatures = ligatures && !cell
  let compression = typography
    .map(t => t.compression)
    .unwrap_or("doNotCompress")
  let grid = typography.bind(t => t.characterGrid)
  let measured = self.measured_shape
  self.measured_shape = None
  let inserted : Array[String] = []
  let original_outline_bytes = self.outline_bytes
  errdefer {
    self.measured_shape = None
    for key in inserted {
      self.outlines.remove(key)
    }
    self.outline_bytes = original_outline_bytes
  }
  guard !self.fonts.is_empty() else {
    @failure.reject("missing-font", "Load a font before shaping")
  }
  guard primary >= 0 && primary < self.fonts.length() else {
    @failure.reject("missing-font", "Unknown primary font")
  }
  let limit = if cell { CellTextUnits } else { ParagraphTextUnits }
  guard text.length() <= limit &&
    !tracking.is_nan() &&
    !tracking.is_inf() &&
    tracking.abs() <= 1584 &&
    size > 0 &&
    size <= 1024 &&
    language.length() <= 64 else {
    @failure.reject("limit-exceeded", "Text probe input exceeds budget")
  }
  let chars = paragraph.chars
  let (source_context, context_start) = context.unwrap_or((chars, 0))
  let context_chars = if caps {
    source_context.map(capital_char)
  } else {
    source_context
  }
  guard context_start >= 0 &&
    context_start <= context_chars.length() &&
    chars.length() <= context_chars.length() - context_start &&
    context_chars.length() <= limit else {
    @failure.reject("invalid-operation", "Invalid shaping text context")
  }
  if advances is Some((values, start)) {
    guard start >= 0 &&
      start < values.length() &&
      text.length() < values.length() - start &&
      values.length() <= limit + 1 else {
      @failure.reject(
        "invalid-operation", "Invalid shaping advance destination",
      )
    }
  }
  let offsets : Array[Int32] = []
  let mut offset = 0
  for ch in chars {
    offsets.push(offset)
    offset += if ch.to_int() > 0xffff { 2 } else { 1 }
  }
  offsets.push(offset)
  let grapheme_ranges = @linebreak.grapheme_indices_uax29(text)
  let clusters = Array::make(text.length(), 0)
  for (start, end) in grapheme_ranges {
    for index in start..<end {
      clusters[index] = start
    }
  }
  let runs : Array[Run] = []
  let char_runs : Array[Int32] = []
  let diagnostics : Array[GlyphDiagnostic] = []
  let mut inherited = @common.Script::from_string("Latn")
  let mut c_start = 0
  for (g_start, g_end) in grapheme_ranges {
    let mut c_end = c_start
    while c_end < chars.length() && offsets[c_end] < g_end {
      c_end += 1
    }
    if c_end <= c_start {
      continue
    }
    let font = self.pick_cluster_font(
      chars, c_start, c_end, g_start, primary, caps, diagnostics,
    )
    for i in c_start..<c_end {
      let ch = chars[i]
      let script = @unicode.script(ch.to_uint())
      let tag = script.to_iso15924_tag().to_string()
      let script = if tag == "Zyyy" || tag == "Zinh" {
        inherited
      } else {
        inherited = script
        script
      }
      let level = paragraph.levels[i]
      if runs.last() is Some(run) &&
        run.font == font &&
        run.level == level &&
        run.script.to_tag() == script.to_tag() &&
        (
          kerning != "words" ||
          (!ch.is_whitespace() && !chars[i - 1].is_whitespace())
        ) &&
        !spacing.contains(offsets[i]) {
        runs[runs.length() - 1] = { ..run, end: i + 1, }
      } else {
        runs.push({ start: i, end: i + 1, font, level, script, })
      }
      char_runs.push(runs.length() - 1)
    }
    c_start = c_end
  }
  let visual : Array[Int32] = []
  for i in bidi_order(paragraph) {
    let index = char_runs[i]
    if visual.last() != Some(index) {
      visual.push(index)
    }
  }
  let trailing_space : Map[Int32, Double] = Map([])
  let tracked : Map[Int32, Double] = Map([])
  let glyphs : Array[Glyph] = []
  let outlines : Array[Outline] = []
  let run_views : Array[GlyphRun] = []
  let controls : Array[Caret] = []
  let work = @tables.layout_work_budget()
  let mut x = 0.0
  for index in visual {
    let run = runs[index]
    let face = self.fonts[run.font]
    let ratio = size / face.upem.to_double()
    // A fitting measurement can supply the immediately following paint pass.
    let buffer = if geometry &&
      context is Some(_) &&
      visual.length() == 1 &&
      measured is Some(measured) &&
      measured.text == text &&
      measured.size == size &&
      measured.language == language &&
      measured.start == run.start &&
      measured.end == run.end &&
      measured.font == run.font &&
      measured.level == run.level &&
      measured.script == run.script &&
      measured.context_start == context_start &&
      measured.tracking == tracking &&
      measured.kerning == kerning &&
      measured.ligatures == ligatures &&
      measured.caps == caps &&
      measured.context == context_chars {
      measured.buffer
    } else {
      let buffer = @buffer.Buffer::new()
      let start = context_start + run.start
      let end = context_start + run.end
      // The pinned shaper reads only five scalars on either side of the run.
      // The run itself is supplied separately, with its original UTF-16 clusters.
      let context_set = if context_chars.length() <= ParagraphTextUnits {
        buffer.set_text_context(context_chars[:], start, end)
      } else {
        let before = context_chars[(start - 5).max(0):start]
        let after = context_chars[end:(end + 5).min(context_chars.length())]
        let neighbors = [..before, ..after]
        buffer.set_text_context(neighbors[:], before.length(), before.length())
      }
      guard context_set else {
        @failure.reject("invalid-operation", "Invalid shaping text context")
      }
      for i in run.start..<run.end {
        buffer.add_char(
          @bidi.get_mirrored(
            if caps {
              capital_char(chars[i])
            } else {
              chars[i]
            },
            run.level,
          ),
          cluster=clusters[offsets[i]].max(offsets[run.start]),
        )
      }
      buffer.set_direction(
        if run.level % 2 == 1 {
          @common.direction_rtl
        } else {
          @common.direction_ltr
        },
      )
      buffer.set_script(run.script)
      buffer.set_language(
        @common.Language::from_string(resolve_shape_language(language)),
      )
      // shortcut: disable global fraction substitutions until the pinned shaper supports context masks.
      let features = buffer
        .gsub_features()
        .iter()
        .filter(tag => {
          !["frac", "numr", "dnom"].contains(tag.to_string()) &&
          (kerning != "none" || tag.to_string() != "kern") &&
          (
            (ligatures && tracking == 0) ||
            run.script.to_iso15924_tag().to_string() == "Arab" ||
            !["liga", "clig"].contains(tag.to_string())
          )
        })
        .collect()
      buffer.set_gsub_features(features)
      buffer.set_gpos_features(features)
      // Route collections/fonts containing AAT morx through HarfBuzz AAT shaper.
      let shape_result = if face.has_morx {
        match @aat_shaper.shape(face.font, buffer) {
          Ok(_) => Ok(())
          Err(_) => {
            dedup_push(self.color_diagnostics, "aat-shape-fallback")
            @shaper.shape(face.font, buffer, work~)
          }
        }
      } else {
        @shaper.shape(face.font, buffer, work~)
      }
      match shape_result {
        Err(@buffer.Layout(@tables.LimitExceeded)) =>
          @failure.reject(
            "limit-exceeded", "OpenType substitution glyph budget exceeded",
          )
        Err(@buffer.Layout(@tables.WorkLimitExceeded)) =>
          @failure.reject(
            "limit-exceeded", "OpenType lookup work budget exceeded",
          )
        Err(error) =>
          @failure.reject("shaping-failed", "OpenType shaping failed: \{error}")
        Ok(_) => ()
      }
      if !geometry && context is Some(_) && visual.length() == 1 {
        self.measured_shape = Some({
          text,
          size,
          language,
          start: run.start,
          end: run.end,
          font: run.font,
          level: run.level,
          script: run.script,
          context: context_chars,
          context_start,
          tracking,
          kerning,
          ligatures,
          caps,
          buffer,
        })
      }
      buffer
    }
    if geometry {
      run_views.push({
        start: offsets[run.start],
        end: offsets[run.end],
        level: run.level,
        font: run.font,
        script: run.script.to_iso15924_tag().to_string(),
        language,
      })
    }
    let gap = spacing.get(offsets[run.end]).unwrap_or(0)
    let gap = if gap > 0 &&
      buffer
      .positions()
      .iter()
      .fold(init=0, (sum, position) => sum + position.x_advance) >
      0 {
      gap
    } else {
      0.0
    }
    if run.level % 2 == 1 {
      x += gap
    } else if gap > 0 {
      trailing_space[offsets[run.end]] = gap
    }
    // The MoonBit shaper returns logical order; emit horizontal RTL in visual order.
    let compress = compression == "compressPunctuation" ||
      compression == "compressPunctuationAndJapaneseKana"
    let adjusted = tracking != 0 || cell || compress || grid is Some(_)
    let cluster_widths : Map[Int32, Double] = Map([])
    if adjusted {
      for i in 0..<buffer.len() {
        let cluster = buffer.infos()[i].cluster
        cluster_widths[cluster] = cluster_widths.get(cluster).unwrap_or(0) +
          buffer.positions()[i].x_advance.to_double() * ratio
      }
    }
    for visual_index in 0..<buffer.len() {
      let i = if run.level % 2 == 1 {
        buffer.len() - visual_index - 1
      } else {
        visual_index
      }
      let position = buffer.positions()[i]
      let info = buffer.infos()[i]
      guard info.cluster >= 0 && info.cluster < text.length() else {
        @failure.reject("shaping-failed", "Invalid shaping source cluster")
      }
      // Substitution can clear glyph Unicode; source clusters retain control identity.
      let control = bidi_control(text[info.cluster].to_uint())
      let advance = if control {
        0.0
      } else {
        position.x_advance.to_double() * ratio
      }
      let next = if run.level % 2 == 1 { i - 1 } else { i + 1 }
      let extra = if adjusted &&
        !control &&
        (
          next < 0 ||
          next >= buffer.len() ||
          buffer.infos()[next].cluster != info.cluster
        ) {
        let width = cluster_widths.get(info.cluster).unwrap_or(0)
        // Spreadsheet shaping rounds each complete cluster's advance at 96 dpi.
        let rounded = if cell { (width / 0.75).round() * 0.75 } else { width }
        let fitted = match text.get_char(info.cluster) {
          Some(character) => {
            let shrink = if compress && width >= size * 0.75 {
              width *
              east_asian_compression(
                character,
                compression == "compressPunctuationAndJapaneseKana",
              )
            } else {
              0
            }
            match grid {
              Some(grid) => grid.advance(character, (rounded - shrink).max(0))
              None => rounded - shrink
            }
          }
          None => rounded
        }
        let extra = (fitted + tracking).max(0) - width
        tracked[info.cluster] = extra
        extra
      } else {
        0.0
      }
      if geometry && control {
        for offset in [info.cluster, info.cluster + 1] {
          controls.push({ offset, before: x, after: x, })
        }
      }
      if advances is Some((values, start)) {
        let index = start + info.cluster
        let (width, gap) = values[index]
        values[index] = (width + advance + extra, gap)
      }
      if geometry && !control {
        let (key, path, fresh) = match face.color_kind {
          ColrV0 | ColrV1 =>
            match
              resolve_font_colr_primitives(
                face,
                info.codepoint,
                "000000",
                0.0,
                0.0,
                ratio,
              ) {
              (Some(_), colr_diags) => {
                for code in colr_diags {
                  dedup_push(self.color_diagnostics, code)
                }
                ("", "", false)
              }
              (None, colr_diags) => {
                for code in colr_diags {
                  dedup_push(self.color_diagnostics, code)
                }
                self.outline(run.font, info.codepoint) catch {
                  _ => ("", "", false)
                }
              }
            }
          Sbix | Cbdt =>
            match
              self.extract_bitmap_glyph(
                run.font,
                info.codepoint,
                size.round().to_int().max(1),
              ) {
              Ok(Some(_)) => ("", "", false)
              Ok(None) =>
                self.outline(run.font, info.codepoint) catch {
                  _ => ("", "", false)
                }
              Err(_) => ("", "", false)
            }
          None => self.outline(run.font, info.codepoint)
        }
        if fresh {
          inserted.push(key)
          outlines.push({ key, path, })
        }
        glyphs.push({
          id: info.codepoint,
          cluster: info.cluster,
          font: run.font,
          outline: key,
          strokeWidth: 0,
          x: x + position.x_offset.to_double() * ratio,
          y: -position.y_offset.to_double() * ratio,
          scale: ratio,
          advance: position.x_advance,
          yAdvance: position.y_advance,
          xOffset: position.x_offset,
          yOffset: position.y_offset,
        })
      }
      x += advance + extra
    }
    if run.level % 2 == 0 {
      x += gap
    }
    if advances is Some((values, start)) {
      let index = start + offsets[run.end]
      let (width, previous) = values[index]
      values[index] = (width, previous + gap)
    }
  }
  let fonts = if geometry { self.font_info() } else { [] }
  {
    text,
    carets: if geometry {
      self
      .shape_carets(text, glyphs, run_views, controls, tracked, caret_units?)
      .map(caret => {
        let gap = trailing_space.get(caret.offset).unwrap_or(0)
        {
          ..caret,
          before: caret.before + gap,
          after: caret.after +
          (if caret.offset == text.length() { gap } else { 0.0 }),
        }
      })
    } else {
      []
    },
    glyphs,
    outlines,
    runs: run_views,
    fonts,
    diagnostics,
    width: x,
    fontBytes: self.font_bytes,
    outlineBytes: self.outline_bytes,
  }
}
