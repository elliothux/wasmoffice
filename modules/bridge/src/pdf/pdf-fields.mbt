///|
fn field_spec_value(
  s : @proto.PdfFieldSpecInput,
) -> @model.PdfFieldDesign raise @failure.Failure {
  guard s.options.length() <= @model.FieldOptionCount else {
    @failure.reject("invalid-operation", "Bounded field options are required")
  }
  {
    name: s.name,
    tooltip: s.tooltip,
    kind: s.kind,
    placement: placement_value(s.placement),
    options: s.options.map(opt => (opt.value, opt.label)),
    value: s.value,
    defaultValue: s.defaultValue,
    readOnly: s.readOnly,
    required: s.required,
    multiline: s.multiline,
    multiSelect: s.multiSelect,
    maxLength: s.maxLength.value,
    font: s.font,
    size: s.size.value,
    color: s.color,
    background: s.background,
    border: s.border.value,
  }
}

///|
fn field_widgets_value(
  widgets : Array[@proto.PdfFieldWidgetInput],
) -> Array[@model.PdfFieldWidgetDesign] raise @failure.Failure {
  guard widgets.length() <= @model.FieldWidgetCount else {
    @failure.reject("invalid-operation", "Bounded field widgets are required")
  }
  widgets.map(w => {
    id: w.id,
    page: w.page,
    placement: placement_value(w.placement),
    border: w.border.value,
    borderColor: w.borderColor,
    background: w.background,
    exportValue: w.exportValue,
  })
}

///|
let field_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "pdfFieldDesign": (_context, session, input) => {
    let command : @proto.PdfFieldRequest = @common.request(input)
    ToJson::to_json(session.field_design(command.revision.value, command.field)).stringify()
  },
  "createPdfField": (context, session, input) => {
    let command : @proto.CreatePdfFieldRequest = @common.request(input)
    session
    .create_field(
      command.revision.value,
      command.page,
      field_spec_value(command.spec),
      context.probe,
      command.profile.value,
    )
    .stringify()
  },
  "updatePdfFieldDesign": (context, session, input) => {
    let command : @proto.UpdatePdfFieldDesignRequest = @common.request(input)
    session
    .update_field_design(
      command.revision.value,
      command.field,
      field_spec_value(command.spec),
      field_widgets_value(command.widgets),
      context.probe,
      command.profile.value,
    )
    .stringify()
  },
  "renamePdfField": (_context, session, input) => {
    let command : @proto.RenamePdfFieldRequest = @common.request(input)
    session
    .rename_field(command.revision.value, command.field, command.name)
    .stringify()
  },
  "deletePdfField": (_context, session, input) => {
    let command : @proto.PdfFieldRequest = @common.request(input)
    session.delete_field(command.revision.value, command.field).stringify()
  },
  "duplicatePdfField": (_context, session, input) => {
    let command : @proto.DuplicatePdfFieldRequest = @common.request(input)
    session
    .duplicate_field(
      command.revision.value,
      command.field,
      command.name,
      command.dx.value,
      command.dy.value,
    )
    .stringify()
  },
  "setPdfFieldValue": (context, session, input) => {
    let command : @proto.SetPdfFieldValueRequest = @common.request(input)
    context.domains
    .pdf(
      session.set_field(
        command.revision.value,
        command.field,
        command.value,
        context.probe,
        command.profile.value,
      ),
    )
    .stringify()
  },
}
