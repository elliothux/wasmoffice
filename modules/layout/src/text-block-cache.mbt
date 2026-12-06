///|
// Cached arrays are private. Callers receive independent mutable geometry.
fn TextBlock::copy_geometry(self : TextBlock) -> TextBlock {
  {
    height: self.height,
    widths: self.widths.copy(),
    lines: self.lines.map(line => {
      line.map(primitive => {
        match primitive {
          Text(text) =>
            Text({
              ..text,
              runs: text.runs.map(run => { ..run, glyphs: run.glyphs.copy(), }),
            })
          Path(path, fill, stroke, width, style) =>
            Path(path.copy(), fill, stroke, width, {
              ..style,
              dash: style.dash.copy(),
            })
          _ => primitive
        }
      })
    }),
  }
}

///|
fn TextBlock::cache_entry(
  self : TextBlock,
  key_units : Int32,
) -> CachedParagraph? {
  let mut units = key_units.to_int64() + 4 + self.widths.length().to_int64()
  // Retain one string per outline key, even when shaping allocated one per glyph.
  let outlines : Map[String, String] = Map([])
  for line in self.lines {
    units += 2
    for primitive in line {
      units += match primitive {
        Transform(_) => 8
        Clip(_) => 6
        Rectangle(fill) => 7 + fill.color.length().to_int64()
        Restore => 2
        Path(path, fill, stroke, _, style) =>
          11 +
          path.length().to_int64() * 7 +
          fill.length().to_int64() +
          stroke.length().to_int64() +
          style.dash.length().to_int64()
        Text(text) => {
          let mut cost = 4L + text.text.length().to_int64()
          for run in text.runs {
            cost += 7 +
              run.text.length().to_int64() +
              run.color.length().to_int64() +
              run.glyphs.length().to_int64() * 13
            guard units + cost <= 1048576L else { return None }
            for index, glyph in run.glyphs {
              if outlines.get(glyph.outline) is Some(outline) {
                run.glyphs[index] = { ..glyph, outline, }
              } else {
                outlines[glyph.outline] = glyph.outline
                cost += glyph.outline.length().to_int64()
              }
            }
          }
          cost
        }
        _ => return None
      }
      guard units <= 1048576L else { return None }
    }
  }
  Some({ lines: [], units: units.to_int(), block: Some(self), })
}
