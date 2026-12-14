///|
fn vertical_text_matrix(right : Double, top : Double) -> Matrix {
  { a: 0, b: 1, c: -1, d: 0, e: right, f: top, }
}

///|
fn Matrix::moved(self : Matrix, x : Double, y : Double) -> Matrix {
  {
    ..self,
    e: self.e + x - self.a * x - self.c * y,
    f: self.f + y - self.b * x - self.d * y,
  }
}

///|
fn Matrix::rectangle(self : Matrix, rect : Border) -> Border {
  let (x, y) = self.point(rect.x, rect.y)
  let (right, bottom) = self.point(rect.x + rect.width, rect.y + rect.height)
  {
    x: x.min(right),
    y: y.min(bottom),
    width: (right - x).abs(),
    height: (bottom - y).abs(),
  }
}

///|
fn Line::logical_point(self : Line, x : Double, y : Double) -> (Double, Double) {
  if self.vertical is Some(matrix) {
    (y - matrix.f, matrix.e - x)
  } else {
    (x, y)
  }
}

///|
fn PlacedRun::paint_vertical(
  self : PlacedRun,
  fonts : Array[FontInfo],
  line : Line,
  output : Array[PositionedPrimitive],
) -> Unit {
  let clusters = self.glyphs.map(glyph => glyph.cluster)
  let boundaries = clusters.copy()
  boundaries.push(self.text.length())
  boundaries.sort()
  let ends : Map[Int32, Int32] = Map([])
  let mut next = self.text.length()
  for i = boundaries.length() - 1; i >= 0; i = i - 1 {
    let start = boundaries[i]
    if start < next {
      ends[start] = next
      next = start
    }
  }
  fn upright(start : Int32) -> Bool {
    self.text
    .get_char(start)
    .map(character => {
      character_font_class(character.to_uint(), 0) == 1 ||
      cjk_punctuation(character)
    })
    .unwrap_or(false)
  }
  for i = 0; i < clusters.length(); {
    let start = clusters[i]
    let rotate = upright(start)
    let mut j = i + 1
    let mut low = start
    let mut high = ends.get(start).unwrap_or(self.text.length())
    while j < clusters.length() &&
          (clusters[j] == start || (!rotate && !upright(clusters[j]))) {
      low = low.min(clusters[j])
      high = high.max(ends.get(clusters[j]).unwrap_or(self.text.length()))
      j += 1
    }
    if rotate {
      let glyph = self.glyphs[i]
      let font = fonts[glyph.font]
      let center = self.x +
        glyph.x +
        glyph.advance.to_double() * glyph.scale / 2
      let middle = self.baseline +
        glyph.y -
        (font.ascent - font.descent).to_double() * glyph.scale / 2
      output.push(
        Transform({
          a: 0,
          b: -1,
          c: 1,
          d: 0,
          e: center - middle,
          f: line.y + line.height / 2 + center,
        }),
      )
    }
    let text = self.text[low:high].to_owned()
    output.push(
      Text({
        text,
        runs: [
          {
            color: self.color,
            text,
            x: self.x,
            baseline: self.baseline,
            glyphs: self.glyphs[i:j].map(glyph => {
              ..glyph,
              cluster: glyph.cluster - low,
            }),
          },
        ],
      }),
    )
    if rotate {
      output.push(Restore)
    }
    continue j
  }
}
