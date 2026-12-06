///|
// Cell backgrounds and borders precede all cell text, including overflowing text.
priv struct PagePaint {
  width : Double
  height : Double
  fills : Array[@layout.Fill]
  bars : Array[@layout.PositionedPrimitive]
  strokes : Array[@layout.PositionedPrimitive]
  texts : Array[(Array[@layout.PositionedPrimitive], @layout.Border)]
  cells : Array[(Range, @layout.Border)]
  anchors : Array[(Range, @layout.Border)]
}

///|
fn PagePaint::positioned(self : PagePaint) -> @layout.PositionedPage {
  let primitives : Array[@layout.PositionedPrimitive] = []
  for fill in self.fills {
    primitives.push(Rectangle(fill))
  }
  primitives.append(self.bars)
  primitives.append(self.strokes)
  for (items, clip) in self.texts {
    primitives.push(Clip(clip))
    primitives.append(items)
    primitives.push(Restore)
  }
  { width: self.width, height: self.height, primitives, }
}

///|
/// Drop offscreen ink before encoding long cell runs for the screen worker.
/// The line, cell and pane still use the original layout and clipping geometry.
fn PagePaint::clip_screen_text(
  self : PagePaint,
  probe : @layout.TextProbe,
  pane : @layout.Border,
  scale : Double,
) -> Unit {
  guard scale > 0 else { return }
  let many_lines = self.texts.length() > 256
  self.texts.retain(pair => {
    let (items, cell) = pair
    guard items.get(0) is Some(Transform(outer)) &&
      items.get(1) is Some(Transform(inner)) &&
      [outer, inner].all(m => m.a == 1 && m.d == 1 && m.b == 0 && m.c == 0) else {
      return true
    }
    let origin = outer.e + inner.e
    let left = pane.x.max(cell.x) - origin - 1 / scale
    let right = (pane.x + pane.width).min(cell.x + cell.width) -
      origin +
      1 / scale
    let top = pane.y.max(cell.y) - outer.f - inner.f - 1 / scale
    let bottom = (pane.y + pane.height).min(cell.y + cell.height) -
      outer.f -
      inner.f +
      1 / scale
    let mut removed = false
    for i in 2..<items.length() {
      match items[i] {
        Text(text) => {
          guard many_lines || text.text.length() > 256 else { continue }
          let runs = text.runs.map(run => {
            let glyphs = run.glyphs.filter(glyph => {
              guard glyph.strokeWidth == 0 && glyph.scale > 0 else {
                return true
              }
              match probe.outline_boxes.get(glyph.outline) {
                Some([xmin, ymin, xmax, ymax]) => {
                  let x = run.x + glyph.x
                  let y = run.baseline + glyph.y
                  y - ymin * glyph.scale >= top &&
                  y - ymax * glyph.scale <= bottom &&
                  x + xmax * glyph.scale >= left &&
                  x + xmin * glyph.scale <= right
                }
                Some([]) => false
                _ => true
              }
            })
            { ..run, glyphs, }
          })
          removed = runs.all(run => run.glyphs.is_empty())
          items[i] = Text({ ..text, runs, })
        }
        Rectangle(_) | Clip(_) | Path(_, _, _, _, _) | TextRule(_, _, _) => ()
        _ => break
      }
    }
    // Only elide a complete line when its sole paint operation lost all ink.
    !(removed &&
    items is [Transform(_), Transform(_), Text(_), Restore, Restore])
  })
}
