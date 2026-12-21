///|
fn position_value(p : @proto.DocxPosition) -> @model.Position {
  {
    paragraph: p.paragraph.value,
    offset: p.offset.value,
    affinity: p.affinity,
    bidiLevel: p.bidiLevel.map(value => value.value),
    frameStart: p.frameStart.map(value => value.value),
  }
}

///|
fn selection_value(s : @proto.DocxSelection) -> @model.Selection {
  { anchor: position_value(s.anchor), focus: position_value(s.focus), }
}

///|
fn field_selection(json : Json) -> @model.Selection raise @failure.Failure {
  guard json is { "selection": selection, .. } else {
    @failure.reject("invalid-operation", "Explicit selection is required")
  }
  let command : @proto.DocxSelection = @common.request(selection)
  selection_value(command)
}

///|
fn field_position(json : Json) -> @model.Position raise @failure.Failure {
  let command : @proto.DocxPosition = @common.request(json)
  position_value(command)
}
