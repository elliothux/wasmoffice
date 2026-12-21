///|
fn Context::analysis_insert_request(
  self : Context,
  request : Json,
  kind : String,
) -> (@model.Session, @proto.XlsxAnalysisInsertRequest) raise @failure.Failure {
  guard self.xlsx is Some(host) &&
    request is { "settings": Object(fields), .. } &&
    fields.length() == 6 &&
    fields
    .keys()
    .all(key => {
      ["pivot", "field", "name", "caption", "width", "height"].contains(key)
    }) else {
    @failure.reject(
      "invalid-operation",
      "Native " + kind + " settings are required",
    )
  }
  (host.model(), @common.request(request))
}

///|
fn Context::insert_xlsx_slicer(
  self : Context,
  request : Json,
) -> Json raise @failure.Failure {
  let (session, command) = self.analysis_insert_request(request, "slicer")
  let settings = command.settings
  session.insert_slicer(
    command.revision.value,
    command.sheet,
    {
      pivot: settings.pivot,
      field: settings.field.value,
      name: settings.name,
      caption: settings.caption,
      width: settings.width.value,
      height: settings.height.value,
    },
    self.probe,
    command.profile.value,
  )
}

///|
fn Context::insert_xlsx_timeline(
  self : Context,
  request : Json,
) -> Json raise @failure.Failure {
  let (session, command) = self.analysis_insert_request(request, "timeline")
  let settings = command.settings
  session.insert_timeline(
    command.revision.value,
    command.sheet,
    {
      pivot: settings.pivot,
      field: settings.field.value,
      name: settings.name,
      caption: settings.caption,
      width: settings.width.value,
      height: settings.height.value,
    },
    self.probe,
    command.profile.value,
  )
}

///|
fn analysis_frame_rect(
  frame : @proto.XlsxAnalysisFrameSettings,
) -> @layout.Border {
  {
    x: frame.x.value,
    y: frame.y.value,
    width: frame.width.value,
    height: frame.height.value,
  }
}

///|
fn Context::set_xlsx_analysis_frame(
  self : Context,
  request : Json,
  timeline~ : Bool = false,
) -> Json raise @failure.Failure {
  guard self.xlsx is Some(host) &&
    request is { "frame": Object(fields), .. } &&
    fields.length() == 5 &&
    fields
    .keys()
    .all(key => ["anchor", "x", "y", "width", "height"].contains(key)) else {
    @failure.reject("invalid-operation", "Native analysis frame is required")
  }
  let session = host.model()
  let command : @proto.XlsxAnalysisFrameRequest = @common.request(request)
  let frame = command.frame
  let set_frame = if timeline {
    @model.Session::set_timeline_frame
  } else {
    @model.Session::set_slicer_frame
  }
  set_frame(
    session,
    command.revision.value,
    command.sheet,
    command.objectId,
    frame.anchor,
    analysis_frame_rect(frame),
    self.probe,
    command.profile.value,
  )
}

///|
let analysis_handlers : Map[
  String,
  (Context, Json) -> Json raise @failure.Failure,
] = {
  "insertXlsxTimeline": (context, input) => context.insert_xlsx_timeline(input),
  "insertXlsxSlicer": (context, input) => context.insert_xlsx_slicer(input),
  "frameXlsxTimeline": (context, input) => {
    context.set_xlsx_analysis_frame(input, timeline=true)
  },
  "frameXlsxSlicer": (context, input) => context.set_xlsx_analysis_frame(input),
}
