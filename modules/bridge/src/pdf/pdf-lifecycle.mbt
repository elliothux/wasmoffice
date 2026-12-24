///|
fn pdf_budget_value(fields : @common.PdfBudget) -> @model.PdfBudget {
  {
    fileBytes: fields.fileBytes.value,
    objects: fields.objects.value,
    objectNumber: fields.objectNumber.value,
    pages: fields.pages.value,
    revisions: fields.revisions.value,
    depth: fields.depth.value,
    streamBytes: fields.streamBytes.value,
    decodedBytes: fields.decodedBytes.value,
    steps: fields.steps.value,
    outputBytes: fields.outputBytes.value,
  }
}

///|
fn Context::replace_pdf(
  self : Context,
  candidate : @sdk_host.PdfHost,
) -> String raise @failure.Failure {
  errdefer candidate.close()
  let result = candidate.query()
  if self.pdf is Some(previous) {
    previous.close()
  }
  self.clear_pdf_ranges()
  self.source_candidate = None
  self.images.clear()
  self.candidates.clear()
  self.templates.clear()
  self.pdf = Some(candidate)
  result.stringify()
}

///|
let lifecycle_handlers : Map[
  String,
  (Context, Json) -> String raise @failure.Failure,
] = {
  "inputLimits": (_context, _input) => {
    let limits : @proto.PdfInputLimits = {
      fontBytes: @layout.FontInputBytes,
      exportBytes: @layout.ExportBytes,
      rgbaBytes: @layout.ImageBytes,
      importBytes: @model.PdfBudget::default().fileBytes,
      inkStrokeCount: @model.InkStrokeCount,
      inkCoordinates: @model.AnnotationCoordinates,
      textUnits: @model.TextUnits,
    }
    ToJson::to_json(limits).stringify()
  },
  "defaultPdfBudget": (_context, _input) => {
    @model.PdfBudget::default().to_json().stringify()
  },
  "pdfFileBudget": (_context, _input) => {
    @model.PdfBudget::range_default().to_json().stringify()
  },
  "startPdfReader": (context, input) => context.start_pdf_reader(input),
  "openPdfReader": (context, _input) => context.open_pdf_reader(),
  "recoverPdfReader": (context, input) => {
    let request : @proto.OpenPdfRequest = @common.request(input)
    let budget = pdf_budget_value(request.budget)
    let candidate = @model.PdfSession::open_range_recovery(
      context.inputs.read(request.bytes.slot, budget.fileBytes.min(8388608)),
      budget,
    )
    context.replace_pdf(@sdk_host.PdfHost::from_model(candidate, context.probe))
  },
  "supplyPdfRange": (context, input) => context.supply_pdf_range(input),
  "cancelPdfRange": (context, _input) => {
    if context.pdf is Some(host) {
      host.clear_extract_progress()
    }
    context.cancel_pdf_range()
  },
  "cancelPdfStream": (context, _input) => {
    context.range_save = None
    if context.ranged is Some(ranges) {
      ranges.clear()
    }
    "null"
  },
  "defaultPdfOfficeBudget": (_context, _input) => {
    @common.archive_budget().stringify()
  },
  "rasterHeaderPdf": (context, input) => {
    let command : @proto.PdfRasterHeaderRequest = @common.request(input)
    let offset = command.offset.value
    let total = command.total.value
    let bytes = context.inputs.read(command.bytes.slot, @layout.ImageBytes)
    let remaining = total - offset
    guard total <= 9007199254740991.0 &&
      offset >= 0 &&
      offset == offset.trunc() &&
      total == total.trunc() &&
      bytes.length().to_double() >= remaining.min(33) &&
      bytes.length().to_double() <= remaining else {
      @failure.reject("invalid-operation", "Invalid raster header window")
    }
    let header = @common.image_header_window(
      bytes,
      offset.to_int64(),
      total.to_int64(),
    )
    if command.decode == Some(true) &&
      offset == 0 &&
      total == bytes.length().to_double() &&
      header is @common.ImageDimensions(width, height, ..) &&
      @model.decode_upload_raster(bytes) is Some((w, h, rgba)) &&
      width == w &&
      height == h {
      let prepared : PdfRasterOutput = {
        width: w,
        height: h,
        bytes: context.output.add(rgba),
      }
      return ToJson::to_json(prepared).stringify()
    }
    header.to_json().stringify()
  },
  "openPdf": (context, input) => {
    guard input is { "budget": _, .. } else {
      @failure.reject("invalid-budget", "Explicit PDF budget is required")
    }
    if input is { "password": Null, .. } {
      @failure.reject("invalid-operation", "PDF password must be a string")
    }
    let command : @proto.OpenPdfRequest = @common.request(input)
    let budget = pdf_budget_value(command.budget)
    let candidate = @sdk_host.PdfHost::open(
      context.inputs.read(command.bytes.slot, budget.fileBytes),
      budget,
      context.probe,
      password?=command.password,
    )
    context.replace_pdf(candidate)
  },
  "createPdf": (context, input) => {
    guard input is { "budget": _, .. } else {
      @failure.reject("invalid-budget", "Explicit PDF budget is required")
    }
    let command : @proto.CreatePdfRequest = @common.request(input)
    let candidate = @sdk_host.PdfHost::create(
      command.width.value,
      command.height.value,
      pdf_budget_value(command.budget),
      context.probe,
    )
    context.replace_pdf(candidate)
  },
}
