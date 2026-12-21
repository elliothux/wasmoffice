///|
fn chart_settings_value(
  input : Json,
) -> @model.SheetChartSettings raise @failure.Failure {
  guard input is Object(fields) &&
    fields.length() == 8 &&
    fields
    .keys()
    .all(key => {
      [
        "kind", "title", "label", "legend", "holeSize", "categories", "names", "values",
      ].contains(key)
    }) else {
    @failure.reject("invalid-operation", "Chart settings require known fields")
  }
  let command : @proto.XlsxChartSettingsInput = @common.request(input)
  guard command.names.length() <= @model.ChartSeriesCount &&
    command.values.length() <= @model.ChartSeriesCount else {
    @failure.reject("invalid-operation", "Chart reference list exceeds limits")
  }
  {
    kind: command.kind,
    title: command.title,
    label: command.label,
    legend: command.legend,
    hole_size: command.holeSize.value.map(value => value.value),
    categories: command.categories,
    names: command.names,
    values: command.values,
  }
}

///|
let chart_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "getXlsxChart": (context, session, input) => {
    let command : @proto.XlsxSheetProfileRequest = @common.request(input)
    session.charts(
      command.revision.value,
      command.sheet,
      context.probe,
      command.profile.value,
    )
  },
  "insertXlsxChart": (context, session, input) => {
    guard input is { "settings": settings_json, .. } else {
      @failure.reject(
        "invalid-operation", "Chart settings require known fields",
      )
    }
    let settings = chart_settings_value(settings_json)
    let command : @proto.InsertXlsxChartRequest = @common.request(input)
    session.insert_chart(
      command.revision.value,
      command.sheet,
      settings,
      command.width.value,
      command.height.value,
      context.probe,
      command.profile.value,
    )
  },
  "setXlsxChart": (context, session, input) => {
    guard input is { "settings": settings_json, .. } else {
      @failure.reject(
        "invalid-operation", "Chart settings require known fields",
      )
    }
    let settings = chart_settings_value(settings_json)
    let command : @proto.SetXlsxChartRequest = @common.request(input)
    session.set_chart(
      command.revision.value,
      command.sheet,
      command.id,
      settings,
      context.probe,
      command.profile.value,
    )
  },
  "setXlsxChartColor": (context, session, input) => {
    let command : @proto.SetXlsxChartColorRequest = @common.request(input)
    session.set_chart_color(
      command.revision.value,
      command.sheet,
      command.id,
      command.series.value,
      command.point.value.map(index => index.value),
      command.color.value,
      context.probe,
      command.profile.value,
    )
  },
  "insertRangeXlsxChart": (context, session, input) => {
    let command : @proto.InsertRangeXlsxChartRequest = @common.request(input)
    session.insert_chart_range(
      command.revision.value,
      command.sheet,
      command.range,
      command.kind,
      command.title,
      command.width.value,
      command.height.value,
      context.probe,
      command.profile.value,
    )
  },
  "frameXlsxChart": (context, session, input) => {
    let command : @proto.FrameXlsxChartRequest = @common.request(input)
    let frame = command.settings
    session.set_chart_frame(
      command.revision.value,
      command.sheet,
      command.id,
      frame.anchor,
      object_frame_rect(frame),
      frame.name,
      frame.description,
      context.probe,
      command.profile.value,
    )
  },
  "deleteXlsxChart": (context, session, input) => {
    let command : @proto.XlsxObjectIdRequest = @common.request(input)
    session.delete_chart(
      command.revision.value,
      command.sheet,
      command.id,
      context.probe,
      command.profile.value,
    )
  },
}
