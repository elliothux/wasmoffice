///|
fn redaction_region_value(
  r : @proto.PdfRedactionRegion,
) -> @model.PdfRedactionRegion {
  {
    page: r.page,
    x: r.x.value,
    y: r.y.value,
    width: r.width.value,
    height: r.height.value,
  }
}

///|
fn redaction_request(
  input : Json,
) -> (Int32, @proto.PdfRedactionRequest) raise @failure.Failure {
  // Preserve revision-error precedence over the special selection error.
  let revision = @common.request_revision(input)
  guard input is { "regions": Array(regions), .. } &&
    !regions.is_empty() &&
    regions.length() <= @model.RedactionRegionCount else {
    @failure.reject(
      "invalid-selection", "Choose bounded PDF redaction rectangles",
    )
  }
  (revision, @common.request(input))
}

///|
let redaction_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "previewPdfRedaction": (context, session, input) => {
    let (revision, command) = redaction_request(input)
    let result = session.preview_redaction(
      revision,
      command.regions.map(redaction_region_value),
      context.probe,
      command.profile.value,
      decoded=context.images,
    )
    ToJson::to_json(result).stringify()
  },
  "exportPdfRedaction": (context, session, input) => {
    let (revision, command) = redaction_request(input)
    let (bytes, warnings) = session.export_redaction(
      revision,
      command.regions.map(redaction_region_value),
      context.probe,
      command.profile.value,
      decoded=context.images,
    )
    let output : @proto.PdfExportOutput = {
      revision,
      bytes: { slot: context.output.add(bytes), },
      warnings,
    }
    ToJson::to_json(output).stringify()
  },
}
