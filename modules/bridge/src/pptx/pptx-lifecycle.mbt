///|
#derive(@json.FromJson)
priv struct OpenRequest {
  budget : @common.RequestArchiveBudget
  dateTime : String?
}

///|
fn pptx_open_request(
  context : Context,
  input : Json,
) -> OpenRequest raise @failure.Failure {
  guard context.pptx is None && context.ranged is None else {
    @failure.reject("invalid-operation", "A document session is already open")
  }
  guard input is { "budget": _, .. } else {
    @failure.reject("invalid-budget", "Explicit budget is required")
  }
  @common.request(input)
}

///|
fn Context::accept_presentation(
  self : Context,
  host : @sdk_host.PptxHost,
) -> Json raise @failure.Failure {
  errdefer host.close()
  let result = host.query()
  self.pptx = Some(host)
  result
}

///|
let lifecycle_handlers : Map[
  String,
  (Context, Json) -> Json raise @failure.Failure,
] = {
  "inputLimits": (_context, _input) => {
    let limits : @proto.PptxInputLimits = {
      fontBytes: @layout.FontInputBytes,
      exportBytes: @layout.ExportBytes,
      textFragmentUnits: @model.TextFragmentUnits,
      objectFragmentUnits: @model.ObjectFragmentUnits,
      importBytes: @model.SlideImportBytes,
      imageBytes: @model.ImageInputBytes,
      mediaBytes: @model.MediaInputBytes,
      rgbaBytes: @layout.ImageBytes,
      showInkBatchPoints: @model.ShowInkBatchPoints,
    }
    ToJson::to_json(limits)
  },
  "budget": (_context, _input) => {
    archive_budget(budget=@sdk_common.default_pptx_archive_budget())
  },
  "fileBudgetPptx": (_context, _input) => {
    archive_budget(budget=@sdk_common.default_range_archive_budget())
  },
  "startPptxReader": (context, input) => {
    @archive.start_reader_metrics()
    context.start_reader(input)
  },
  "readerMetricsPptx": (context, _input) => {
    let (cache, inflate) = @archive.reader_metrics()
    let ranges = match context.ranged {
      Some(ranged) => ranged.ranges.peak_bytes()
      None => 0
    }
    {
      "peakRangeBytes": ToJson::to_json(ranges),
      "peakEntryCacheBytes": ToJson::to_json(cache),
      "peakInflateBufferBytes": ToJson::to_json(inflate),
    }
  },
  "openPptxReader": (context, _input) => context.open_reader(),
  "cancelPptxRange": (context, _input) => {
    if context.ranged is Some(ranged) {
      if context.pptx is None {
        ranged.close()
        context.ranged = None
      } else {
        ranged.cancel()
      }
    }
    Json::null()
  },
  "beginPptxStream": (context, input) => context.begin_pptx_stream(input),
  "pullPptxStream": (context, _input) => context.pull_pptx_stream(),
  "cancelPptxStream": (context, _input) => context.cancel_pptx_stream(),
  "supplyPptxRange": (context, input) => {
    guard context.ranged is Some(ranged) else {
      @failure.reject("invalid-operation", "PPTX source reader is unavailable")
    }
    let command : @common.SupplyRangeRequest = @common.request(input)
    ranged.ranges.supply(context.inputs, command.bytes.slot)
    Json::null()
  },
  "rasterHeaderPptx": (context, input) => {
    @common.office_upload_header(
      context.inputs,
      input,
      @model.ImageInputBytes,
      @model.verifies_upload_raster,
    )
  },
  "createPptx": (context, input) => {
    let command = pptx_open_request(context, input)
    let budget : @archive.Budget = command.budget.value
    let host = @sdk_host.PptxHost::create(
      budget,
      context.probe,
      date_time?=command.dateTime,
    )
    context.accept_presentation(host)
  },
  "openPptx": (context, input) => {
    let command = pptx_open_request(context, input)
    let budget = command.budget.value
    let source : @common.BytesRequest = @common.request(input)
    let bytes = context.inputs.read(
      source.bytes,
      @archive.fit_budget_i32(
        budget.file_bytes.min(budget.retained_bytes.to_int64()),
      ),
    )
    let host = @sdk_host.PptxHost::open(
      bytes,
      budget,
      context.probe,
      date_time?=command.dateTime,
    )
    context.accept_presentation(host)
  },
}
