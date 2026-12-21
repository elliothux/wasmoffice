///|
#derive(ToJson)
priv struct ConversionResponse {
  revision : Int32
  format : String
  status : String
  reason : String
  warnings : Array[String]
  diagnostics : Array[@convert.ConversionDiagnostic]
  pages : Array[@proto.PdfConvertedPage]
  bytes : Json
}

///|
let conversion_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "convertPdfOffice": (context, session, input) => {
    guard input is { "budget": _, .. } else {
      @failure.reject(
        "invalid-budget", "Explicit Office output budget is required",
      )
    }
    check_pdf_pages_input(input, "pages")
    let command : @proto.ConvertPdfOfficeRequest = @common.request(input)
    let result = @convert.convert(
      session,
      command.revision.value,
      check_pdf_pages(command.pages),
      command.format,
      command.acceptLoss,
      @common.archive_budget_value(command.budget),
      context.probe,
      command.profile.value,
      decoded=context.images,
    )
    let output : ConversionResponse = {
      revision: result.revision,
      format: result.format,
      status: result.status,
      reason: result.reason,
      warnings: result.warnings,
      diagnostics: result.diagnostics,
      pages: result.pages.map(page => {
        source: page.source,
        target: page.target,
      }),
      bytes: match result.bytes {
        Some(bytes) => Json(context.output.add(bytes))
        None => Json::null()
      },
    }
    ToJson::to_json(output).stringify()
  },
}
