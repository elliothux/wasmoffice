///|
fn preview_object_drag(
  session : @model.Session,
  input : Json,
  kind : String,
) -> Json raise @failure.Failure {
  let command : @proto.DragPptxRequest = @common.request(input)
  let label = if kind == "transform" { "Transform" } else { "Adjustment" }
  guard !(input is Object(fields) && fields.contains("candidateOnly")) else {
    @failure.reject(
      "invalid-operation",
      "\{label} preview does not accept candidateOnly",
    )
  }
  let valid_target = match (command.candidateId, command.kind) {
    (None, Some(requested)) => requested == kind
    (Some(_), None) => true
    _ => false
  }
  guard valid_target else {
    @failure.reject(
      "invalid-operation",
      "\{label} preview requires a candidateId or kind \{kind}",
    )
  }
  session.preview_object_drag(
    command.revision.value,
    kind,
    command.dx.value,
    command.dy.value,
    command.handle.value,
    candidate_id=command.candidateId.map(value => value.value),
    start=command.start.map(point => (point.x.value, point.y.value)),
    shift=command.shift.unwrap_or(false),
    center=command.center.unwrap_or(false),
    tolerance=command.tolerance.map(value => value.value).unwrap_or(0),
  )
}

///|
fn drag_candidate(
  session : @model.Session,
  revision : Int32,
  candidate_id : @common.RequestInt?,
  kind : String?,
  dx : Double,
  dy : Double,
  handle : Int32,
  start : (Double, Double)?,
  shift : Bool,
  center : Bool,
  tolerance : Double,
  candidate_only : Bool,
) -> Json raise @failure.Failure {
  match (candidate_id, kind) {
    (Some(id), None) =>
      session.drag(
        revision,
        id.value,
        dx,
        dy,
        handle,
        start~,
        shift~,
        center~,
        tolerance~,
        candidate_only~,
      )
    (None, Some(kind)) =>
      session.begin_drag(
        revision,
        kind,
        dx,
        dy,
        handle,
        start~,
        shift~,
        center~,
        tolerance~,
        candidate_only~,
      )
    _ =>
      @failure.reject(
        "invalid-operation", "Drag requires exactly one of candidateId or kind",
      )
  }
}

///|
fn discard_candidate(
  session : @model.Session,
  revision : Int32,
  id : Int32,
) -> Unit {
  ignore(session.cancel(revision, id)) catch {
    _ => ()
  }
}

///|
let gesture_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "beginGuidePptx": (_context, session, input) => {
    let command : @proto.BeginGuidePptxRequest = @common.request(input)
    session.begin_guide(
      command.revision.value,
      command.x.value,
      command.y.value,
      command.tolerance.value,
    )
  },
  "beginTableDividerPptx": (_context, session, input) => {
    let command : @proto.BeginTableDividerPptxRequest = @common.request(input)
    session.begin_table_divider(
      command.revision.value,
      command.layoutId.value,
      command.x.value,
      command.y.value,
      command.tolerance.value,
    )
  },
  "previewTableDividerPptx": (context, session, input) => {
    let command : @proto.PptxTableDividerDragRequest = @common.request(input)
    session.preview_table_divider(
      command.revision.value,
      command.candidateId.value,
      command.dx.value,
      command.dy.value,
      context.probe,
      command.profile.value,
    )
  },
  "beginPptx": (_context, session, input) => {
    let command : @proto.BeginPptxRequest = @common.request(input)
    session.begin(
      command.revision.value,
      command.kind,
      candidate_only=command.candidateOnly.unwrap_or(false),
    )
  },
  "transformPptx": (_context, session, input) => {
    let command : @proto.TransformPptxRequest = @common.request(input)
    session.transform(
      command.revision.value,
      command.candidateId.value,
      command.x.value,
      command.y.value,
      command.width.value,
      command.height.value,
      slide_position=command.slidePosition.unwrap_or(false),
    )
  },
  "dragPptx": (_context, session, input) => {
    let command : @proto.DragPptxRequest = @common.request(input)
    drag_candidate(
      session,
      command.revision.value,
      command.candidateId,
      command.kind,
      command.dx.value,
      command.dy.value,
      command.handle.value,
      command.start.map(point => (point.x.value, point.y.value)),
      command.shift.unwrap_or(false),
      command.center.unwrap_or(false),
      command.tolerance.map(value => value.value).unwrap_or(0),
      command.candidateOnly.unwrap_or(false),
    )
  },
  "commitPptxDrag": (context, session, input) => {
    let command : @proto.CommitPptxDragRequest = @common.request(input)
    let revision = command.revision.value
    let start = command.start.map(point => (point.x.value, point.y.value))
    let shift = command.shift.unwrap_or(false)
    let center = command.center.unwrap_or(false)
    let tolerance = command.tolerance.map(value => value.value).unwrap_or(0)
    if (command.candidateId, command.kind) is (None, Some(kind)) {
      return session.commit_pointer_drag(
        revision,
        kind,
        command.dx.value,
        command.dy.value,
        command.handle.value,
        tolerance,
        shift,
        center,
        start,
        context.probe,
        command.profile.value,
      )
    }
    errdefer (if command.candidateId is Some(id) {
      discard_candidate(session, revision, id.value)
    })
    let id : @common.RequestInt = @common.request(
      drag_candidate(
        session,
        revision,
        command.candidateId,
        command.kind,
        command.dx.value,
        command.dy.value,
        command.handle.value,
        start,
        shift,
        center,
        tolerance,
        true,
      ),
    )
    errdefer discard_candidate(session, revision, id.value)
    session.finish(revision, id.value, context.probe, command.profile.value)
  },
  "commitPptxFrame": (context, session, input) => {
    let command : @proto.CommitPptxFrameRequest = @common.request(input)
    let revision = command.revision.value
    let id : @common.RequestInt = @common.request(
      session.begin(revision, "transform", candidate_only=true),
    )
    errdefer discard_candidate(session, revision, id.value)
    ignore(
      session.transform(
        revision,
        id.value,
        command.x.value,
        command.y.value,
        command.width.value,
        command.height.value,
        slide_position=true,
        query=false,
      ),
    )
    session.finish(revision, id.value, context.probe, command.profile.value)
  },
  "commitPptxTableDivider": (context, session, input) => {
    let command : @proto.PptxTableDividerDragRequest = @common.request(input)
    let revision = command.revision.value
    let id = command.candidateId.value
    errdefer discard_candidate(session, revision, id)
    ignore(
      session.preview_table_divider(
        revision,
        id,
        command.dx.value,
        command.dy.value,
        context.probe,
        command.profile.value,
      ),
    )
    session.finish(revision, id, context.probe, command.profile.value)
  },
  "previewTransformPptx": (_context, session, input) => {
    preview_object_drag(session, input, "transform")
  },
  "previewAdjustmentPptx": (_context, session, input) => {
    preview_object_drag(session, input, "adjustment")
  },
  "previewPointerPptx": (context, session, input) => {
    let command : @proto.PreviewPointerPptxRequest = @common.request(input)
    session.preview_pointer_drag(
      command.revision.value,
      command.layoutId.value,
      command.kind,
      command.dx.value,
      command.dy.value,
      command.handle.value,
      command.tolerance.map(value => value.value).unwrap_or(0),
      command.shift.unwrap_or(false),
      command.center.unwrap_or(false),
      context.probe,
      command.profile.value,
      context.images,
      start?=command.start.map(point => (point.x.value, point.y.value)),
      save_scene=bytes => context.output.add(bytes),
    )
  },
  "finishPptx": (context, session, input) => {
    let command : @proto.FinishPptxRequest = @common.request(input)
    session.finish(
      command.revision.value,
      command.candidateId.value,
      context.probe,
      command.profile.value,
    )
  },
  "cancelPptx": (_context, session, input) => {
    let command : @proto.CancelPptxRequest = @common.request(input)
    session.cancel(command.revision.value, command.candidateId.value)
  },
}
