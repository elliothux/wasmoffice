///|
let domain_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "docxMathFractions": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.math_fractions(revision)
  },
  "docxMathScripts": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.math_scripts(revision)
  },
  "docxMathExpressions": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.math_expressions(revision)
  },
  "editDocxMathFraction": (context, session, input) => {
    context.edit_math_command(session, "fraction", input)
  },
  "editDocxMathScript": (context, session, input) => {
    context.edit_math_command(session, "script", input)
  },
  "editDocxMath": (context, session, input) => {
    context.edit_math_command(session, "math", input)
  },
  "docxCharts": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.charts(revision)
  },
  "editDocxChart": (context, session, input) => {
    context.edit_chart_command(session, input)
  },
  "docxShapes": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.shapes(revision)
  },
  "editDocxShape": (context, session, input) => {
    context.edit_shape_command(session, input)
  },
  "docxInk": (context, session, input) => context.ink_operation(session, input),
  "docxPictures": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.pictures(revision)
  },
  "editDocxPicture": (context, session, input) => {
    context.edit_picture_command(session, input, false)
  },
  "docxDrawingGesture": (context, session, input) => {
    context.edit_picture_command(session, input, true)
  },
  "insertDocxTable": (context, session, input) => {
    context.docx_table(session, true, input)
  },
  "editDocxTable": (context, session, input) => {
    context.docx_table(session, false, input)
  },
  "docxTableFormula": (_context, session, input) => {
    session.table_formula(@common.request_revision(input))
  },
  "setDocxTableFormula": (_context, session, input) => {
    let request : @proto.SetDocxTableFormulaRequest = @common.request(input)
    session.set_table_formula(request.revision.value, request.instruction)
  },
  "docxTracking": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.tracking(revision)
  },
  "setDocxTracking": (_context, session, input) => {
    let command : @proto.SetDocxTrackingRequest = @common.request(input)
    session.track_changes(
      command.revision.value,
      command.author.value,
      command.date,
    )
  },
  "docxRevisions": (_context, session, input) => {
    let revision = @common.request_revision(input)
    session.revisions(revision)
  },
  "docxReviewView": (_context, session, input) => {
    Json(session.review_view(@common.request_revision(input)))
  },
  "setDocxReviewView": (_context, session, input) => {
    let request : @proto.SetDocxReviewViewRequest = @common.request(input)
    session.set_review_view(request.revision.value, request.mode)
  },
  "docxContentControls": (_context, session, input) => {
    session.content_controls(@common.request_revision(input))
  },
  "setDocxContentControl": (_context, session, input) => {
    let command : @proto.SetDocxContentControlRequest = @common.request(input)
    session.set_content_control(
      command.revision.value,
      command.id.value,
      command.value,
    )
  },
  "setDocxBoundControlData": (_context, session, input) => {
    let command : @proto.SetDocxContentControlRequest = @common.request(input)
    session.set_bound_control_data(
      command.revision.value,
      command.id.value,
      command.value,
    )
  },
  "removeDocxContentControl": (_context, session, input) => {
    let command : @proto.RemoveDocxContentControlRequest = @common.request(
      input,
    )
    session.remove_content_control(command.revision.value, command.id.value)
  },
  "docxRevisionGeometry": (context, session, input) => {
    let revision = @common.request_revision(input)
    let layout = context.current_layout(input)
    let geometry : @proto.DocxRevisionGeometryRequest = @common.request(input)
    {
      "layoutId": context.layout_id,
      "revision": layout.revision,
      "rects": session.revision_rects(revision, layout, geometry.revisionId),
    }
  },
  "resolveDocxRevisions": (context, session, input) => {
    context.resolve_revision_command(session, input)
  },
}
