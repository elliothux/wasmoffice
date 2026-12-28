///|
pub(all) struct PositionedRun {
  color : String
  text : String
  glyphs : Array[Glyph]
  x : Double
  baseline : Double
}

///|
pub(all) struct PositionedText {
  text : String
  runs : Array[PositionedRun]
}

///|
pub(all) struct PathStyle {
  fillAlpha : Double
  strokeAlpha : Double
  evenOdd : Bool
  dash : Array[Double]
  cap : Int32
  join : Int32
  miter : Double
}

///|
pub fn PathStyle::solid() -> PathStyle {
  {
    evenOdd: false,
    fillAlpha: 1,
    strokeAlpha: 1,
    dash: [],
    cap: 0,
    join: 0,
    miter: 10,
  }
}

///|
pub fn PathStyle::validate(self : PathStyle) -> Unit raise @failure.Failure {
  guard self.fillAlpha >= 0 &&
    self.fillAlpha <= 1 &&
    self.strokeAlpha >= 0 &&
    self.strokeAlpha <= 1 &&
    self.dash.length() <= 256 &&
    self.dash.all(v => v >= 0 && v <= 1000000000) &&
    (self.dash.is_empty() || self.dash.any(v => v > 0)) &&
    self.cap >= 0 &&
    self.cap <= 2 &&
    self.join >= 0 &&
    self.join <= 2 &&
    self.miter >= 1 &&
    self.miter <= 1000 else {
    @failure.reject("invalid-drawing", "Invalid positioned path style")
  }
}

///|
pub(all) enum PositionedPrimitive {
  Rectangle(Fill)
  GradientRectangle(Border, Array[GradientStop])
  RadialGradientRectangle(Border, Array[GradientStop])
  PatternRectangle(Border, Double, Bytes, String, String, screen_device~ : Bool)
  Stroke(Border, String, Double)
  FractionalScreenStroke(Border, String, Double)
  Text(PositionedText)
  TextRule(Array[PathSegment], String, Double)
  Image(PlacedImage, Double)
  BitmapGlyph(PlacedImage, ppem_x~ : Int32, ppem_y~ : Int32, opacity~ : Double)
  Path(Array[PathSegment], String, String, Double, PathStyle)
  Transform(Matrix)
  Clip(Border)
  ClipPath(Array[PathSegment], Bool)
  ImageFrame(Border)
  PixelCenters
  IntegerScreenGlyphs
  CachedDrawing(String, Array[DrawCommand])
  SceneBoundary(String)
  Restore
}

///|
pub(all) struct PositionedPage {
  width : Double
  height : Double
  primitives : Array[PositionedPrimitive]
}

///|
pub(all) struct PositionedDocument {
  pages : Array[PositionedPage]
  fonts : Array[FontInfo]
  links : Array[PageLink]
}

///|
pub fn PositionedDocument::drawing_images(
  self : PositionedDocument,
  images : Images,
) -> Array[String] raise @failure.Failure {
  let keys : Map[String, Unit] = Map([])
  for page in self.pages {
    for primitive in page.primitives {
      if primitive is Image(image, _) {
        keys[images.get(image.key).identity] = ()
      } else if primitive is BitmapGlyph(image, ..) {
        keys[image.key] = ()
      }
    }
  }
  keys.keys().to_array()
}

///|
fn collect_bitmap_glyph_keys(
  commands : Array[DrawCommand],
  seen : Map[String, Unit],
  out : Array[String],
) -> Unit {
  for command in commands {
    match command {
      BitmapGlyph(image, ..) =>
        if !seen.contains(image.key) {
          seen[image.key] = ()
          out.push(image.key)
        }
      Layer(_, children) | Tile(_, _, _, _, _, _, _, children) =>
        collect_bitmap_glyph_keys(children, seen, out)
      Mask(mask, children, ..) => {
        collect_bitmap_glyph_keys(mask, seen, out)
        collect_bitmap_glyph_keys(children, seen, out)
      }
      CachedDrawing(_, body) => collect_bitmap_glyph_keys(body, seen, out)
      _ => ()
    }
  }
}

///|
/// Return unique `bmp:` glyph source keys referenced by `regions` in emission order.
pub fn drawing_bitmap_glyph_keys(
  regions : Array[DrawingRegion],
) -> Array[String] {
  let seen : Map[String, Unit] = Map([])
  let out : Array[String] = []
  for region in regions {
    collect_bitmap_glyph_keys(region.commands, seen, out)
  }
  out
}

///|
/// Append unique `bmp:` glyph source keys emitted inside `regions` to `target`.
pub fn append_bitmap_glyph_images(
  target : Array[String],
  regions : Array[DrawingRegion],
) -> Unit {
  let seen : Map[String, Unit] = Map([])
  for key in target {
    seen[key] = ()
  }
  for region in regions {
    collect_bitmap_glyph_keys(region.commands, seen, target)
  }
}

///|
pub fn Layout::positioned(
  self : Layout,
  window~ : Set[Int32]? = None,
) -> PositionedDocument {
  {
    fonts: self.fonts,
    links: [],
    pages: self.pages.mapi((index, page) => {
      if window is Some(window) && !window.contains(index) {
        return { width: page.width, height: page.height, primitives: [], }
      }
      let primitives : Array[PositionedPrimitive] = []
      primitives.push(SceneBoundary("background"))
      if self.background.to_lower() != "ffffff" {
        primitives.push(
          Rectangle({
            x: 0,
            y: 0,
            width: page.width,
            height: page.height,
            color: self.background,
          }),
        )
      }
      if self.running.get(index) is Some(running) {
        {
          ..running,
          lines: running.lines.filter(line => line.container != -3),
        }.paint(primitives, self.fonts, "running")
        {
          ..page,
          lines: page.lines + running.lines.filter(line => line.container == -3),
        }.paint(primitives, self.fonts, "body")
      } else {
        page.paint(primitives, self.fonts, "body")
      }
      { width: page.width, height: page.height, primitives, }
    }),
  }
}

///|
fn PageFrame::paint(
  self : PageFrame,
  out : Array[PositionedPrimitive],
  fonts : Array[FontInfo],
  scope : String,
) -> Unit {
  let floating = self.floating_images()
  out.push(SceneBoundary(scope + ":behind"))
  for (_, image) in floating {
    if image.anchor.unwrap().behind {
      image.paint(out, fonts)
    }
  }
  out.push(SceneBoundary(scope + ":table"))
  for fill in self.fills {
    out.push(Rectangle(fill))
  }
  for border in self.borders {
    border.paint(out)
  }
  let mut previous = ""
  let positions : Map[String, Int32] = Map([])
  for line in self.lines {
    let id = "\{scope}:\{line.container}:\{line.paragraph}"
    if id != previous {
      let ordinal = positions.get(id).unwrap_or(0)
      positions[id] = ordinal + 1
      out.push(SceneBoundary("\{id}:\{ordinal}"))
      previous = id
    }
    if line.cellClip is Some(rect) {
      out.push(Clip(rect))
    }
    out.append(line.positioned(fonts, self.width, align_text_rules=true))
    if line.cellClip is Some(_) {
      out.push(Restore)
    }
  }
  out.push(SceneBoundary(scope + ":floating"))
  for (_, image) in floating {
    if !image.anchor.unwrap().behind {
      image.paint(out, fonts)
    }
  }
  out.push(SceneBoundary(scope + ":border"))
  for border in self.pageBorders {
    out.push(Rectangle(border))
  }
}

///|
pub fn PositionedDocument::drawing(
  self : PositionedDocument,
  images : Images,
  clear~ : Bool = true,
  stroke_raster~ : StrokeRaster = IntegerStroke,
  glyph_raster~ : GlyphRaster = IntegerGlyphs,
  share_empty~ : Bool = false,
  probe? : TextProbe,
) -> Array[DrawingRegion] raise @failure.Failure {
  let fractional_screen = stroke_raster is FractionalStroke
  let coverage = stroke_raster is CoverageStroke
  let mut empty : DrawingRegion? = None
  self.pages.map(page => {
    if share_empty &&
      page.primitives.is_empty() &&
      empty is Some(region) &&
      region.width.reinterpret_as_uint64() == page.width.reinterpret_as_uint64() &&
      region.height.reinterpret_as_uint64() ==
      page.height.reinterpret_as_uint64() {
      return region
    }
    let commands : Array[DrawCommand] = [
      ClipRect({ x: 0, y: 0, width: page.width, height: page.height, }),
    ]
    let nodes : Array[SceneSpan] = []
    let mut node_id = "paper"
    let mut node_start = 1
    if clear {
      commands.push(
        FillRect(
          {
            x: 0,
            y: 0,
            width: page.width,
            height: page.height,
            color: "ffffff",
          },
          screen_fractional=fractional_screen,
        ),
      )
    }
    for primitive in page.primitives {
      match primitive {
        SceneBoundary(id) => {
          if commands.length() > node_start && !node_id.is_empty() {
            nodes.push({
              nodeId: node_id,
              start: node_start,
              end: commands.length(),
            })
          }
          node_id = id
          node_start = commands.length()
        }
        Rectangle(fill) =>
          commands.push(FillRect(fill, screen_fractional=fractional_screen))
        GradientRectangle(rect, stops) => {
          validate_gradient(rect, stops)
          commands.push(GradientRect(rect, stops))
        }
        RadialGradientRectangle(rect, stops) => {
          validate_gradient(rect, stops)
          commands.push(RadialGradientRect(rect, stops, circles=None))
        }
        PatternRectangle(rect, period, mask, zero, one, screen_device~) => {
          validate_pattern(rect, period, mask, zero, one)
          commands.push(
            PatternRect(rect, period, mask, zero, one, screen_device~),
          )
        }
        Stroke(rect, color, width) =>
          commands.push(StrokeRect(rect, color, width, screen_fractional=false))
        FractionalScreenStroke(rect, color, width) =>
          commands.push(StrokeRect(rect, color, width, screen_fractional=true))
        Image(image, opacity) => {
          guard !opacity.is_nan() &&
            !opacity.is_inf() &&
            opacity >= 0 &&
            opacity <= 1 else {
            @failure.reject(
              "invalid-drawing", "Invalid positioned image opacity",
            )
          }
          if opacity != 1 {
            commands.push(
              Style({ ..DrawStyle::default(), fillAlpha: opacity, }),
            )
          }
          commands.push(
            Image(
              { ..image, key: images.get(image.key).identity, },
              crop=None,
              preserve_pixels=fractional_screen,
            ),
          )
          if opacity != 1 {
            commands.push(Style(DrawStyle::default()))
          }
        }
        BitmapGlyph(image, ppem_x~, ppem_y~, opacity~) => {
          guard !opacity.is_nan() &&
            !opacity.is_inf() &&
            opacity >= 0 &&
            opacity <= 1 else {
            @failure.reject("invalid-drawing", "Invalid bitmap glyph opacity")
          }
          commands.push(BitmapGlyph(image, ppem_x~, ppem_y~, opacity~))
        }
        Path(path, fill, stroke, width, pen) => {
          pen.validate()
          let style = {
            ..DrawStyle::default(),
            fillAlpha: pen.fillAlpha,
            strokeAlpha: pen.strokeAlpha,
            evenOdd: pen.evenOdd,
            dash: pen.dash,
            cap: pen.cap,
            join: pen.join,
            miter: pen.miter,
          }
          commands.push(Style(style))
          commands.push(
            DrawCommand::Path(path, fill, stroke, width).prepare_fill_outline(
              style,
            ),
          )
          commands.push(Style(DrawStyle::default()))
        }
        TextRule(path, color, width) =>
          commands.push(TextRule(path, color, width))
        Transform(matrix) => commands.push(Transform(matrix))
        Clip(rect) => commands.push(ClipRect(rect))
        ImageFrame(rect) => commands.push(ImageFrame(rect))
        ClipPath(path, even_odd) => commands.push(ClipPath(path, even_odd))
        PixelCenters => if !coverage { commands.push(PixelCenters) }
        IntegerScreenGlyphs =>
          if !coverage {
            commands.push(IntegerScreenGlyphs)
          }
        CachedDrawing(key, body) => commands.push(CachedDrawing(key, body))
        Restore => close_drawing_scope(commands)
        Text(text) =>
          for run in text.runs {
            let color_expanded : Array[PositionedPrimitive] = []
            if probe is Some(active_probe) {
              for glyph in run.glyphs {
                guard glyph.outline.is_empty() else { continue }
                guard active_probe.fonts.get(glyph.font) is Some(font) else {
                  continue
                }
                match font.color_kind {
                  ColrV0 | ColrV1 =>
                    if active_probe.resolve_colr_glyph(
                        glyph.font,
                        glyph.id,
                        run.color,
                        run.x + glyph.x,
                        run.baseline + glyph.y,
                        glyph.scale,
                      )
                      is (Some(prims), _) {
                      color_expanded.append(prims)
                    }
                  Sbix | Cbdt => {
                    let target_ppem = (glyph.scale * font.upem.to_double())
                      .round()
                      .to_int()
                      .max(1)
                    if active_probe.extract_bitmap_glyph(
                        glyph.font,
                        glyph.id,
                        target_ppem,
                      )
                      is Ok(Some(bmp)) {
                      let placed = bitmap_glyph_placed_image(
                        bmp,
                        run.x + glyph.x,
                        run.baseline + glyph.y,
                        glyph.scale,
                        font.upem,
                      )
                      color_expanded.push(
                        BitmapGlyph(
                          placed,
                          ppem_x=bmp.ppem_x,
                          ppem_y=bmp.ppem_y,
                          opacity=1.0,
                        ),
                      )
                    }
                  }
                  None => ()
                }
              }
            }
            for item in color_expanded {
              match item {
                Transform(matrix) => commands.push(Transform(matrix))
                ClipPath(path, even_odd) =>
                  commands.push(ClipPath(path, even_odd))
                Restore => close_drawing_scope(commands)
                Path(path, fill, stroke, width, pen) => {
                  let style = {
                    ..DrawStyle::default(),
                    fillAlpha: pen.fillAlpha,
                    strokeAlpha: pen.strokeAlpha,
                    evenOdd: pen.evenOdd,
                    dash: pen.dash,
                    cap: pen.cap,
                    join: pen.join,
                    miter: pen.miter,
                  }
                  commands.push(Style(style))
                  commands.push(
                    DrawCommand::Path(path, fill, stroke, width).prepare_fill_outline(
                      style,
                    ),
                  )
                  commands.push(Style(DrawStyle::default()))
                }
                GradientRectangle(rect, stops) => {
                  validate_gradient(rect, stops)
                  commands.push(GradientRect(rect, stops))
                }
                RadialGradientRectangle(rect, stops) => {
                  validate_gradient(rect, stops)
                  commands.push(RadialGradientRect(rect, stops, circles=None))
                }
                BitmapGlyph(image, ppem_x~, ppem_y~, opacity~) =>
                  commands.push(BitmapGlyph(image, ppem_x~, ppem_y~, opacity~))
                _ => ()
              }
            }
            commands.push(
              Glyphs(
                run.x,
                run.baseline,
                run.color,
                run.glyphs.filter_map(glyph => {
                  guard !glyph.outline.is_empty() else { return None }
                  let font = self.fonts
                    .get(glyph.font)
                    .unwrap_or_else(() => {
                      @failure.reject(
                        "missing-font", "Unknown positioned glyph font",
                      )
                    })
                  guard font.bbox.length() == 4 &&
                    font.bbox[0] >= -65536 &&
                    font.bbox[1] >= -65536 &&
                    font.bbox[2] <= 65536 &&
                    font.bbox[3] <= 65536 &&
                    font.bbox[0] <= font.bbox[2] &&
                    font.bbox[1] <= font.bbox[3] else {
                    @failure.reject(
                      "malformed-font", "Invalid positioned font bounds",
                    )
                  }
                  Some({
                    outline: glyph.outline,
                    upem: font.upem,
                    fontBounds: Some(
                      (font.bbox[0], font.bbox[1], font.bbox[2], font.bbox[3]),
                    ),
                    strokeWidth: glyph.strokeWidth,
                    x: glyph.x,
                    y: glyph.y,
                    scaleX: glyph.scale,
                    scaleY: -glyph.scale,
                  })
                }),
              ),
            )
          }
      }
    }
    if commands.length() > node_start && !node_id.is_empty() {
      nodes.push({ nodeId: node_id, start: node_start, end: commands.length(), })
    }
    commands.push(Restore)
    if !fractional_screen {
      annotate_gradient_clips(commands, device=coverage)
    }
    let region = {
      width: page.width,
      height: page.height,
      strokeRaster: stroke_raster,
      glyphRaster: if fractional_screen {
        FractionalGlyphs
      } else {
        glyph_raster
      },
      commands,
      nodes,
    }
    if share_empty && page.primitives.is_empty() {
      empty = Some(region)
    }
    region
  })
}

///|
fn close_drawing_scope(commands : Array[DrawCommand]) -> Unit {
  // The outer page clip remains a separate canvas scope.
  let count = commands.length()
  if count >= 3 &&
    commands[count - 2] is ClipRect(clip) &&
    commands[count - 1] is Image(image, crop=None, preserve_pixels~) {
    let x = clip.x.max(image.x)
    let y = clip.y.max(image.y)
    let visible : Border = {
      x,
      y,
      width: (clip.x + clip.width).min(image.x + image.width) - x,
      height: (clip.y + clip.height).min(image.y + image.height) - y,
    }
    commands[count - 2] = Image(
      image,
      crop=Some((clip, visible)),
      preserve_pixels~,
    )
    ignore(commands.pop())
  } else {
    commands.push(Restore)
  }
}

///|
pub(all) struct TextBlock {
  lines : Array[Array[PositionedPrimitive]]
  widths : Array[Double]
  height : Double
}

///|
/// Resolve text with the same shaping, fallback and line breaking as document text.
pub fn TextProbe::text_block(
  self : TextProbe,
  text : String,
  style : TextStyle,
  profile : Map[String, String],
  width : Double,
  wrap : Bool,
  justify~ : Bool = false,
  cell~ : Bool = false,
) -> TextBlock raise @failure.Failure {
  self.span_block(
    [{ node: 0, text, style, drawing: None, field: "", }],
    style.size,
    profile,
    width,
    wrap,
    justify~,
    cell~,
  )
}

///|
/// Shape mixed text styles with the same bounded paragraph layout as plain blocks.
/// `justify` expands word gaps on nonfinal lines; line breaking and source text stay intact.
/// `distributed` also expands final lines and centers lines containing a single word.
/// `cell` uses native spreadsheet font metrics; other text keeps paragraph metrics.
pub fn TextProbe::span_block(
  self : TextProbe,
  spans : Array[Span],
  nominal_size : Double,
  profile : Map[String, String],
  width : Double,
  wrap : Bool,
  justify~ : Bool = false,
  distributed~ : Bool = false,
  cell~ : Bool = false,
) -> TextBlock raise @failure.Failure {
  self.check()
  guard spans.all(span => span.drawing is None && span.field.is_empty()) else {
    @failure.reject(
      "unsupported-text", "Text blocks require ordinary text spans",
    )
  }
  let mut units = 0
  for span in spans {
    guard span.text.length() <= CellTextUnits - units else {
      @failure.reject("limit-exceeded", "Cell text layout exceeds budget")
    }
    units += span.text.length()
  }
  guard spans.length() <= CellTextUnits && width > 0 && width <= 14400 else {
    @failure.reject("limit-exceeded", "Cell text layout exceeds budget")
  }
  let justify_paragraph = justify && !cell && !distributed
  let paragraph : Paragraph = {
    id: 0,
    container: 0,
    nominalSize: nominal_size,
    frame: None,
    defaultTab: 36,
    tabs: [],
    decimalSymbol: ".",
    // DrawingML shape text joins native paragraphs with a newline.
    expandSoftBreak: !justify_paragraph,
    spans,
    before: 0,
    after: 0,
    line: Auto(240),
    lineGrid: None,
    eastAsian: None,
    left: 0,
    right: 0,
    first: 0,
    align: if justify_paragraph {
      "both"
    } else {
      "left"
    },
    pageBreakBefore: false,
    keepLines: false,
    keepNext: false,
    widowControl: false,
    suppressLineNumbers: false,
    rtl: false,
    marker: None,
    readOnlyReason: "",
  }
  let cache = ParagraphCache::new(self, profile)
  let key = if paragraph.finite_geometry() {
    Some({
      source: Block(
        nominal_size.reinterpret_as_uint64(),
        spans.map(span => (span.node, span.text, span.style)),
        justify,
        distributed,
      ),
      width: width.reinterpret_as_uint64(),
      profile: cache.profile,
      startOffset: 0,
      baseLevel: None,
      inTable: false,
      wrap,
      ligatures: true,
      cell,
      writerTwips: true,
      missingGlyphs: false,
    })
  } else {
    None
  }
  if key is Some(key) &&
    self.paragraphs.get(key) is Some({ block: Some(block), .. }) {
    return block.copy_geometry()
  }
  let available = if wrap { width } else { 1000000000.0 }
  let measured = paragraph_lines(self, paragraph, profile, available, cell~) catch {
    Failure(code="layout-overflow", ..) =>
      paragraph_lines(self, paragraph, profile, 1000000000.0, cell~)
    error => raise error
  }
  let lines : Array[Array[PositionedPrimitive]] = []
  let widths : Array[Double] = []
  let mut y = 0.0
  let fonts = self.font_info()
  for index, item in measured {
    let line = if distributed ||
      (cell && justify && index + 1 < measured.length()) {
      justified_line(item.line, width, wordsOnly=true)
    } else {
      item.line
    }
    let x = if distributed && !line.justified {
      (width - line.width).max(0) / 2
    } else if justify && !line.justified && line.baseLevel % 2 == 1 {
      (width - line.width).max(0)
    } else {
      0.0
    }
    lines.push(
      [
        Transform({ a: 1, b: 0, c: 0, d: 1, e: x, f: y, }),
        ..line.positioned(fonts, width),
        Restore,
      ],
    )
    widths.push(line.width)
    y += line.height
  }
  let block = { lines, widths, height: y, }
  if key is Some(key) && block.cache_entry(key.units()) is Some(entry) {
    cache.keep(key, entry)
    self.retain_text_cache(cache)
    if self.paragraphs.contains(key) {
      return block.copy_geometry()
    }
  }
  block
}

///|
/// Paint one laid-out line, including its decorations and clipping.
pub fn Line::positioned(
  self : Line,
  fonts : Array[FontInfo],
  width : Double,
  underline_descent? : Double,
  align_text_rules~ : Bool = false,
) -> Array[PositionedPrimitive] {
  let line = self
  let primitives : Array[PositionedPrimitive] = []
  if line.vertical is Some(matrix) {
    primitives.push(Transform(matrix))
  }
  if line.clip {
    primitives.push(Clip({ x: 0, y: line.y, width, height: line.height, }))
  }
  if line.markerImage is Some(image) {
    primitives.push(Image(image, 1))
  }
  for image in line.drawings {
    if image.anchor is None {
      image.paint(primitives, fonts)
    }
  }
  for x in line.bars {
    primitives.push(
      Rectangle({
        x: x - 0.25,
        y: line.y,
        width: 0.5,
        height: line.height,
        color: "000000",
      }),
    )
  }
  if line.lineNumber is Some(number) {
    primitives.push(
      Text({
        text: number.text,
        runs: [
          {
            color: number.color,
            text: number.text,
            glyphs: number.glyphs,
            x: number.x,
            baseline: number.baseline,
          },
        ],
      }),
    )
  }
  for run in line.paint_runs() {
    for decoration in run.decorations {
      if !decoration.highlight.is_empty() {
        primitives.push(
          Rectangle({
            x: run.x + decoration.x,
            y: line.y,
            width: decoration.width,
            height: line.height,
            color: decoration.highlight,
          }),
        )
      }
    }
  }
  if line.vertical is Some(_) {
    for run in line.paint_runs() {
      run.paint_vertical(fonts, line, primitives)
    }
  } else {
    primitives.push(
      Text({
        text: line.markerText + line.display_text(objects=false),
        runs: line
        .paint_runs()
        .map(run => {
          color: run.color,
          text: run.text,
          glyphs: run.glyphs,
          x: run.x,
          baseline: run.baseline,
        }),
      }),
    )
  }
  let descent = underline_descent.unwrap_or_else(() => {
    let mut descent = 0.0
    for run in line.paint_runs() {
      for range in run.bidi {
        let font = fonts[range.font]
        descent = descent.max(
          font.descent.to_double() * run.nominalSize / font.upem.to_double(),
        )
      }
    }
    descent
  })
  for run in line.paint_runs() {
    let thickness = run.nominalSize / 18
    let baseline = run.baseline + run.rise
    for decoration in run.decorations {
      for
        (enabled, y) in [
          (decoration.underline, baseline + descent * 0.4 - run.rise.min(0)),
          (decoration.strike, run.baseline - run.size * 0.27),
        ] {
        if enabled {
          let path = [
            Move(run.x + decoration.x, y + thickness / 2),
            Line(run.x + decoration.x + decoration.width, y + thickness / 2),
          ]
          primitives.push(
            if align_text_rules {
              TextRule(path, run.color, thickness)
            } else {
              Path(path, "", run.color, thickness, PathStyle::solid())
            },
          )
        }
      }
    }
  }
  if line.clip {
    primitives.push(Restore)
  }
  if line.vertical is Some(_) {
    primitives.push(Restore)
  }

  primitives
}
