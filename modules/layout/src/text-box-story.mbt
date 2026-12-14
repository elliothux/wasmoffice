///|
priv struct TextBoxStory {
  layout : Layout
  frames : Array[(Int32, Int32, PlacedDrawingFrame)]
  source : Array[Paragraph]
}

///|
fn TextBoxStory::physical(self : TextBoxStory, hit : Hit) -> Hit {
  { ..hit, page: self.frames[hit.page].0, }
}

///|
fn TextBoxStory::empty_hit(self : TextBoxStory, frame : Int32) -> Hit {
  let (page, _, drawing) = self.frames[frame]
  guard drawing.content is TextBox(_, text) else { abort("Text box required") }
  let (paragraph, offset, affinity, reason) = for i = frame - 1
                                                  i >= 0
                                                  i = i - 1 {
    if self.layout.pages[i].lines.last() is Some(line) {
      break (line.paragraph, line.end, "before", line.readOnlyReason)
    }
  } nobreak {
    let first = self.source[0]
    (first.id, 0, "after", first.readOnlyReason)
  }
  {
    paragraph,
    offset,
    affinity,
    bidiLevel: None,
    frameStart: None,
    drawingStart: None,
    page,
    line: 0,
    x: drawing.x + text.insets[3],
    y: drawing.y + text.insets[0],
    height: (drawing.height - text.insets[0] - text.insets[2])
    .min(self.source[0].nominalSize)
    .max(0),
    horizontal: false,
    reason,
  }
}

///|
fn TextBoxStory::visible_end(self : TextBoxStory) -> (Int32, Int32)? {
  for index = self.layout.pages.length() - 1; index >= 0; index = index - 1 {
    if self.layout.pages[index].lines.last() is Some(line) {
      return Some((line.paragraph, line.end))
    }
  }
  None
}

///|
fn TextBoxStory::rank(self : TextBoxStory, paragraph : Int32) -> Int32 {
  for index, p in self.source {
    if p.id == paragraph {
      return index
    }
  }
  -1
}

///|
fn TextBoxStory::display_position(
  self : TextBoxStory,
  position : (Int32, Int32, String),
) -> (Int32, Int32, String) {
  let rank = self.rank(position.0)
  if rank >= 0 &&
    position.1 >= 0 &&
    self.visible_end() is Some((paragraph, end)) &&
    (
      rank > self.rank(paragraph) ||
      (position.0 == paragraph && position.1 > end)
    ) &&
    position.1 <=
    self.source[rank].spans.fold(init=0, (sum, span) => {
      sum + span.logical_text().length()
    }) {
    (paragraph, end, "before")
  } else {
    position
  }
}

///|
fn TextBoxStory::caret(
  self : TextBoxStory,
  paragraph : Int32,
  offset : Int32,
  affinity : String,
  bidi_level? : Int32,
  frame_start? : Int32,
) -> Hit raise @failure.Failure {
  if self.visible_end() is None {
    let rank = self.rank(paragraph)
    guard rank >= 0 &&
      offset >= 0 &&
      offset <=
      self.source[rank].spans.fold(init=0, (sum, span) => {
        sum + span.logical_text().length()
      }) else {
      @failure.reject("invalid-position", "Unknown text box position")
    }
    return { ..self.empty_hit(0), paragraph, offset, affinity, }
  }
  let (visible, stop, side) = self.display_position(
    (paragraph, offset, affinity),
  )
  if visible != paragraph || stop != offset {
    let tail = self.layout.caret(visible, stop, side)
    return self.physical({ ..tail, paragraph, offset, affinity, })
  }
  self.physical(
    self.layout.caret(paragraph, offset, affinity, bidi_level?, frame_start?),
  )
}

///|
fn TextBoxStory::compare_positions(
  self : TextBoxStory,
  a : (Int32, Int32),
  b : (Int32, Int32),
) -> Int32 raise @failure.Failure {
  ignore(self.caret(a.0, a.1, "after"))
  ignore(self.caret(b.0, b.1, "after"))
  if a.0 == b.0 {
    a.1.compare(b.1)
  } else {
    self.rank(a.0).compare(self.rank(b.0))
  }
}

///|
fn TextBoxStory::move_caret(
  self : TextBoxStory,
  position : (Int32, Int32, String),
  direction : String,
  goal_x? : Double,
  bidi_level? : Int32,
  frame_start? : Int32,
) -> Hit raise @failure.Failure {
  if self.visible_end() is None {
    return self.caret(position.0, position.1, position.2)
  }
  let visible = self.display_position(position)
  let hit = if visible == position {
    self.layout.move_caret(
      position,
      direction,
      goal_x?,
      bidi_level?,
      frame_start?,
    )
  } else {
    self.layout.move_caret(visible, direction, goal_x?)
  }
  self.physical(hit)
}

///|
fn TextBoxStory::selection_rects(
  self : TextBoxStory,
  anchor : (Int32, Int32, String),
  focus : (Int32, Int32, String),
) -> Array[SelectionRect] raise @failure.Failure {
  if self.visible_end() is None {
    return []
  }
  self.layout
  .selection_rects(self.display_position(anchor), self.display_position(focus))
  .map(rect => { ..rect, page: self.frames[rect.page].0, })
}
