///|
#derive(@json.FromJson)
priv struct GuideRequest {
  revision : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  tolerance : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct BeginRequest {
  revision : @common.RequestInt
  kind : String
  candidateOnly : Bool?
}

///|
#derive(@json.FromJson)
priv struct BeginTableDividerRequest {
  revision : @common.RequestInt
  layoutId : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  tolerance : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct PreviewTableDividerRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
  dx : @common.RequestNumber
  dy : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
#derive(@json.FromJson)
priv struct TransformRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  slidePosition : Bool?
}

///|
#derive(@json.FromJson)
priv struct CommitFrameRequest {
  revision : @common.RequestInt
  x : @common.RequestNumber
  y : @common.RequestNumber
  width : @common.RequestNumber
  height : @common.RequestNumber
  profile : @common.RequestProfile
}

///|
#derive(@json.FromJson)
priv struct GestureProfile {
  profile : @common.RequestProfile
}

///|
#derive(@json.FromJson)
priv struct PointerPreviewTarget {
  layoutId : @common.RequestInt
  profile : @common.RequestProfile
}

///|
#derive(@json.FromJson)
priv struct DragPoint {
  x : @common.RequestNumber
  y : @common.RequestNumber
}

///|
#derive(@json.FromJson)
priv struct DragRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt?
  kind : String?
  candidateOnly : Bool?
  dx : @common.RequestNumber
  dy : @common.RequestNumber
  handle : @common.RequestInt
  start : DragPoint?
  shift : Bool?
  center : Bool?
  tolerance : @common.RequestNumber?
}

///|
#derive(@json.FromJson)
priv struct FinishRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
  profile : @common.RequestProfile
}

///|
#derive(@json.FromJson)
priv struct CancelRequest {
  revision : @common.RequestInt
  candidateId : @common.RequestInt
}

///|
fn preview_object_drag(
  session : @model.Session,
  input : Json,
  kind : String,
) -> Json raise @failure.Failure {
  let command : DragRequest = @common.request(input)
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
  command : DragRequest,
  candidate_only : Bool,
) -> Json raise @failure.Failure {
  let start = command.start.map(point => (point.x.value, point.y.value))
  let shift = command.shift.unwrap_or(false)
  let center = command.center.unwrap_or(false)
  let tolerance = command.tolerance.map(value => value.value).unwrap_or(0)
  match (command.candidateId, command.kind) {
    (Some(id), None) =>
      session.drag(
        command.revision.value,
        id.value,
        command.dx.value,
        command.dy.value,
        command.handle.value,
        start~,
        shift~,
        center~,
        tolerance~,
        candidate_only~,
      )
    (None, Some(kind)) =>
      session.begin_drag(
        command.revision.value,
        kind,
        command.dx.value,
        command.dy.value,
        command.handle.value,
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
    let command : GuideRequest = @common.request(input)
    session.begin_guide(
      command.revision.value,
      command.x.value,
      command.y.value,
      command.tolerance.value,
    )
  },
  "beginTableDividerPptx": (_context, session, input) => {
    let command : BeginTableDividerRequest = @common.request(input)
    session.begin_table_divider(
      command.revision.value,
      command.layoutId.value,
      command.x.value,
      command.y.value,
      command.tolerance.value,
    )
  },
  "previewTableDividerPptx": (context, session, input) => {
    let command : PreviewTableDividerRequest = @common.request(input)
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
    let command : BeginRequest = @common.request(input)
    session.begin(
      command.revision.value,
      command.kind,
      candidate_only=command.candidateOnly.unwrap_or(false),
    )
  },
  "transformPptx": (_context, session, input) => {
    let command : TransformRequest = @common.request(input)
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
    let command : DragRequest = @common.request(input)
    drag_candidate(session, command, command.candidateOnly.unwrap_or(false))
  },
  "commitPptxDrag": (context, session, input) => {
    let command : DragRequest = @common.request(input)
    let profile : GestureProfile = @common.request(input)
    let revision = command.revision.value
    if (command.candidateId, command.kind) is (None, Some(kind)) {
      return session.commit_pointer_drag(
        revision,
        kind,
        command.dx.value,
        command.dy.value,
        command.handle.value,
        command.tolerance.map(value => value.value).unwrap_or(0),
        command.shift.unwrap_or(false),
        command.center.unwrap_or(false),
        command.start.map(point => (point.x.value, point.y.value)),
        context.probe,
        profile.profile.value,
      )
    }
    errdefer (if command.candidateId is Some(id) {
      discard_candidate(session, revision, id.value)
    })
    let id : @common.RequestInt = @common.request(
      drag_candidate(session, command, true),
    )
    errdefer discard_candidate(session, revision, id.value)
    session.finish(revision, id.value, context.probe, profile.profile.value)
  },
  "commitPptxFrame": (context, session, input) => {
    let command : CommitFrameRequest = @common.request(input)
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
    let command : PreviewTableDividerRequest = @common.request(input)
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
    let target : PointerPreviewTarget = @common.request(input)
    let command : DragRequest = @common.request(input)
    session.preview_pointer_drag(
      command.revision.value,
      target.layoutId.value,
      command.kind.unwrap_or(""),
      command.dx.value,
      command.dy.value,
      command.handle.value,
      command.tolerance.map(value => value.value).unwrap_or(0),
      command.shift.unwrap_or(false),
      command.center.unwrap_or(false),
      context.probe,
      target.profile.value,
      context.images,
      start?=command.start.map(point => (point.x.value, point.y.value)),
      save_scene=bytes => context.output.add(bytes),
    )
  },
  "finishPptx": (context, session, input) => {
    let command : FinishRequest = @common.request(input)
    session.finish(
      command.revision.value,
      command.candidateId.value,
      context.probe,
      command.profile.value,
    )
  },
  "cancelPptx": (_context, session, input) => {
    let command : CancelRequest = @common.request(input)
    session.cancel(command.revision.value, command.candidateId.value)
  },
}
