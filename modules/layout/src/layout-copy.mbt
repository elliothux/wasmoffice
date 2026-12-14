///|
fn PlacedRun::copy_geometry(
  self : PlacedRun,
  outlines~ : Map[String, (String, Int32)]? = None,
) -> PlacedRun {
  {
    ..self,
    sources: self.sources.copy(),
    glyphs: if outlines is Some(pool) {
      self.glyphs.map(glyph => { ..glyph, outline: pool[glyph.outline].0, })
    } else {
      self.glyphs.copy()
    },
    bidi: self.bidi.copy(),
    decorations: self.decorations.copy(),
  }
}

///|
fn Line::copy_geometry(
  self : Line,
  outlines~ : Map[String, (String, Int32)]? = None,
) -> Line {
  {
    ..self,
    runs: self.runs.map(run => run.copy_geometry(outlines~)),
    marker: self.marker.map(run => run.copy_geometry(outlines~)),
    lineNumber: self.lineNumber.map(run => run.copy_geometry(outlines~)),
    carets: self.carets.copy(),
    caretPortions: self.caretPortions.copy(),
    bars: self.bars.copy(),
    drawings: self.drawings.map(image => {
      ..image,
      content: image.content.copy(),
    }),
  }
}

///|
fn CellArea::copy_geometry(self : CellArea) -> CellArea {
  { ..self, paragraphs: self.paragraphs.copy(), }
}

///|
fn PageFrame::copy_geometry(
  self : PageFrame,
  outlines~ : Map[String, (String, Int32)]? = None,
  share_geometry~ : Bool = false,
) -> PageFrame {
  {
    ..self,
    lines: if share_geometry {
      self.lines.copy()
    } else {
      self.lines.map(line => line.copy_geometry(outlines~))
    },
    borders: self.borders.copy(),
    fills: self.fills.copy(),
    cellAreas: if share_geometry {
      self.cellAreas.copy()
    } else {
      self.cellAreas.map(area => area.copy_geometry())
    },
  }
}

///|
fn PageFrame::validate_images(
  self : PageFrame,
  images : Images,
) -> Unit raise @failure.Failure {
  for line in self.lines {
    if line.markerImage is Some(image) {
      ignore(images.get(image.key))
    }
    for image in line.drawings {
      if image.content is Picture(key, _) {
        ignore(images.get(key))
      }
      if image.content is Metafile(file) {
        file.supply_images(images)
      }
    }
  }
}
