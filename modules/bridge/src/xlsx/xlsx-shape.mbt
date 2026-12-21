///|
fn shape_settings_value(
  s : @proto.XlsxShapeSettingsInput,
) -> @model.ShapeSettings {
  {
    kind: s.kind,
    anchor: s.anchor,
    rect: {
      x: s.x.value,
      y: s.y.value,
      width: s.width.value,
      height: s.height.value,
    },
    name: s.name,
    description: s.description,
    fill: s.fill.value,
    stroke: s.stroke.value,
    line_width: s.lineWidth.value,
    text: s.text,
    font: s.font,
    bold: s.bold,
    italic: s.italic,
    size: s.size.value,
    color: s.color,
    wrap: s.wrap,
    align: s.align,
    vertical: s.vertical,
    insets: [
      s.insets.left.value,
      s.insets.top.value,
      s.insets.right.value,
      s.insets.bottom.value,
    ],
  }
}

///|
let shape_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "shapesXlsx": (context, session, input) => {
    let command : @proto.XlsxSheetProfileRequest = @common.request(input)
    session.shapes(
      command.revision.value,
      command.sheet,
      context.probe,
      command.profile.value,
    )
  },
  "insertShapeXlsx": (context, session, input) => {
    let command : @proto.InsertShapeXlsxRequest = @common.request(input)
    session.insert_shape(
      command.revision.value,
      command.sheet,
      command.kind,
      command.width.value,
      command.height.value,
      command.text,
      context.probe,
      command.profile.value,
    )
  },
  "setShapeXlsx": (context, session, input) => {
    let command : @proto.SetShapeXlsxRequest = @common.request(input)
    session.set_shape(
      command.revision.value,
      command.sheet,
      command.id,
      shape_settings_value(command.settings),
      context.probe,
      command.profile.value,
    )
  },
  "deleteShapeXlsx": (context, session, input) => {
    let command : @proto.XlsxObjectIdRequest = @common.request(input)
    session.delete_shape(
      command.revision.value,
      command.sheet,
      command.id,
      context.probe,
      command.profile.value,
    )
  },
}
