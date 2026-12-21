///|
fn text_spec_value(s : @proto.PdfTextSpecInput) -> @model.PdfTextSpec {
  {
    placement: placement_value(s.placement),
    text: s.text,
    font: s.font,
    size: s.size.value,
    color: s.color,
    role: s.role,
    foreground: s.foreground,
  }
}

///|
let object_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "pdfObjects": (context, session, input) => {
    let command : @proto.PdfPageReadRequest = @common.request(input)
    let result = session.objects(
      command.revision.value,
      command.page,
      context.probe,
      command.profile.value,
    )
    ToJson::to_json(result).stringify()
  },
  "addPdfText": (context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.PdfAddTextRequest = @common.request(input)
    session
    .add_text(
      command.revision.value,
      check_pdf_pages(command.pages),
      text_spec_value(command.spec),
      context.probe,
      command.profile.value,
    )
    .stringify()
  },
  "setPdfPageNumbers": (context, session, input) => {
    check_pdf_pages_input(input, "pages")
    let command : @proto.PdfAddTextRequest = @common.request(input)
    session
    .add_text(
      command.revision.value,
      check_pdf_pages(command.pages),
      text_spec_value(command.spec),
      context.probe,
      command.profile.value,
      replace_numbers=true,
    )
    .stringify()
  },
  "replacePdfText": (context, session, input) => {
    let command : @proto.ReplacePdfTextRequest = @common.request(input)
    session
    .replace_text(
      command.revision.value,
      command.page,
      command.object,
      text_spec_value(command.spec),
      context.probe,
      command.profile.value,
    )
    .stringify()
  },
  "addPdfImage": (context, session, input) => {
    if input is { "replace": Null, .. } {
      @failure.reject(
        "invalid-operation", "PDF image replacement identity must be text",
      )
    }
    let command : @proto.AddPdfImageRequest = @common.request(input)
    session
    .add_image(
      command.revision.value,
      command.page,
      placement_value(command.placement),
      command.pixelWidth.value,
      command.pixelHeight.value,
      context.inputs.read(command.bytes.slot, @layout.ImageBytes),
      context.probe,
      command.profile.value,
      replace=command.replace.unwrap_or(""),
    )
    .stringify()
  },
  "movePdfObject": (context, session, input) => {
    let command : @proto.MovePdfObjectRequest = @common.request(input)
    session
    .move_object(
      command.revision.value,
      command.page,
      command.object,
      placement_value(command.placement),
      context.probe,
      command.profile.value,
    )
    .stringify()
  },
  "cropPdfImage": (context, session, input) => {
    let command : @proto.CropPdfImageRequest = @common.request(input)
    session
    .crop_image(
      command.revision.value,
      command.page,
      command.object,
      crop_value(command.crop),
      context.probe,
      command.profile.value,
    )
    .stringify()
  },
  "deletePdfObject": (context, session, input) => {
    let command : @proto.DeletePdfObjectRequest = @common.request(input)
    session
    .delete_object(
      command.revision.value,
      command.page,
      command.object,
      context.probe,
      command.profile.value,
    )
    .stringify()
  },
}
