///|
fn annotation_style_value(
  s : @proto.PdfAnnotationStyleInput,
) -> (@model.PdfAnnotationStyle, @model.PdfAnnotationAppearance?) raise @failure.Failure {
  let appearance : @model.PdfAnnotationAppearance? = match s.appearance {
    Some(value) => Some(@common.request(value))
    None => None
  }
  (
    {
      placement: placement_value(s.placement),
      color: s.color,
      opacity: s.opacity.value,
      border: s.border.value,
      author: s.author,
      text: s.text,
    },
    appearance,
  )
}

///|
fn check_pdf_coordinates(
  points : Array[@common.RequestNumber],
) -> Array[Double] raise @failure.Failure {
  guard points.length() <= @model.AnnotationCoordinates else {
    @failure.reject("invalid-operation", "Coordinates exceed budget")
  }
  points.map(point => point.value)
}

///|
fn check_pdf_ink_strokes(
  strokes : Array[Array[@common.RequestNumber]],
) -> Array[Array[Double]] raise @failure.Failure {
  guard !strokes.is_empty() && strokes.length() <= @model.InkStrokeCount else {
    @failure.reject("invalid-operation", "Bounded ink strokes are required")
  }
  let mut remaining = @model.AnnotationCoordinates
  for stroke in strokes {
    guard stroke.length() <= remaining else {
      @failure.reject("invalid-operation", "Ink coordinates exceed budget")
    }
    remaining -= stroke.length()
  }
  strokes.map(stroke => stroke.map(point => point.value))
}

///|
let annotation_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "pdfAnnotation": (_context, session, input) => {
    let command : @proto.PdfAnnotationRequest = @common.request(input)
    let result = session.annotation_details(
      command.revision.value,
      command.page,
      command.annotation,
    )
    ToJson::to_json(result).stringify()
  },
  "pdfAnnotationThread": (_context, session, input) => {
    let command : @proto.PdfAnnotationRequest = @common.request(input)
    let result = session.annotation_thread(
      command.revision.value,
      command.page,
      command.annotation,
    )
    ToJson::to_json(result).stringify()
  },
  "editPdfAnnotation": (_context, session, input) => {
    let command : @proto.EditPdfAnnotationRequest = @common.request(input)
    let (style, appearance) = annotation_style_value(command.style)
    session
    .edit_annotation(
      command.revision.value,
      command.page,
      command.annotation,
      style,
      appearance?,
    )
    .stringify()
  },
  "replyPdfAnnotation": (_context, session, input) => {
    let command : @proto.ReplyPdfAnnotationRequest = @common.request(input)
    session
    .reply_annotation(
      command.revision.value,
      command.page,
      command.annotation,
      command.text,
      command.author,
    )
    .stringify()
  },
  "deletePdfAnnotationThread": (_context, session, input) => {
    let command : @proto.PdfAnnotationRequest = @common.request(input)
    session
    .delete_annotation_thread(
      command.revision.value,
      command.page,
      command.annotation,
    )
    .stringify()
  },
  "updatePdfAnnotation": (_context, session, input) => {
    let command : @proto.UpdatePdfAnnotationRequest = @common.request(input)
    session
    .change_annotation(
      command.revision.value,
      command.page,
      command.annotation,
      command.text,
      false,
    )
    .stringify()
  },
  "deletePdfAnnotation": (_context, session, input) => {
    let command : @proto.PdfAnnotationRequest = @common.request(input)
    session
    .change_annotation(
      command.revision.value,
      command.page,
      command.annotation,
      "",
      true,
    )
    .stringify()
  },
  "addPdfInkAnnotation": (_context, session, input) => {
    let command : @proto.AddPdfInkAnnotationRequest = @common.request(input)
    let (style, _) = annotation_style_value(command.style)
    session
    .add_drawing_annotation(
      command.revision.value,
      command.page,
      {
        kind: "Ink",
        placement: style.placement,
        points: [],
        color: style.color,
        opacity: style.opacity,
        border: style.border,
        author: style.author,
        text: style.text,
        arrow: false,
      },
      strokes=check_pdf_ink_strokes(command.strokes),
      signature=command.signature,
    )
    .stringify()
  },
  "addPdfStampAnnotation": (context, session, input) => {
    let command : @proto.AddPdfStampAnnotationRequest = @common.request(input)
    let (style, _) = annotation_style_value(command.style)
    session
    .add_stamp_annotation(
      command.revision.value,
      command.page,
      style,
      command.pixelWidth.value,
      command.pixelHeight.value,
      context.inputs.read(command.bytes.slot, @layout.ImageBytes),
      command.signature,
    )
    .stringify()
  },
  "addPdfDrawingAnnotation": (_context, session, input) => {
    let command : @proto.AddPdfDrawingAnnotationRequest = @common.request(input)
    let spec = command.spec
    let appearance : @model.PdfAnnotationAppearance? = match spec.appearance {
      Some(value) => Some(@common.request(value))
      None => None
    }
    session
    .add_drawing_annotation(
      command.revision.value,
      command.page,
      {
        kind: spec.kind,
        placement: placement_value(spec.placement),
        points: check_pdf_coordinates(spec.points),
        color: spec.color,
        opacity: spec.opacity.value,
        border: spec.border.value,
        author: spec.author,
        text: spec.text,
        arrow: spec.arrow,
      },
      appearance?,
    )
    .stringify()
  },
  "markPdfText": (_context, session, input) => {
    let command : @proto.MarkPdfTextRequest = @common.request(input)
    session
    .add_highlight(
      command.revision.value,
      command.layoutId.value,
      kind=command.kind,
    )
    .stringify()
  },
}
