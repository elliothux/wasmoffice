///|
#derive(@json.FromJson)
priv struct OpenRequest {
  budget : @common.RequestArchiveBudget
  bytes : @common.RequestInt
  password : String?
}

///|
#derive(@json.FromJson)
priv struct ShapeRequest {
  size : Json
  text : String
  language : String
}

///|
fn Context::require_unopened(
  self : Context,
  input : Json,
) -> Json raise @failure.Failure {
  guard self.docx is None && self.ranged is None else {
    @failure.reject("invalid-operation", "DOCX session is already open")
  }
  guard input is { "budget": budget, .. } else {
    @failure.reject("invalid-budget", "Explicit budget is required")
  }
  budget
}

///|
fn Context::accept_docx(
  self : Context,
  session : @model.Session,
) -> Json raise @failure.Failure {
  errdefer session.close()
  let result = session.query()
  self.docx = Some(session)
  result
}

///|
let lifecycle_handlers : Map[
  String,
  (Context, Json) -> Json raise @failure.Failure,
] = {
  "budget": (_context, _input) => archive_budget(),
  "fileBudgetDocx": (_context, _input) => {
    archive_budget(budget=@archive.Budget::range_file())
  },
  "startDocxReader": (context, input) => {
    @archive.start_reader_metrics()
    context.start_docx_reader(input)
  },
  "readerMetricsDocx": (context, _input) => {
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
  "indexDocxReader": (context, _input) => context.index_docx_reader(),
  "targetDocxReader": (context, _input) => context.target_docx_reader(),
  "cancelDocxRange": (context, _input) => {
    if context.ranged is Some(ranged) {
      if context.docx is None {
        ranged.close()
        context.ranged = None
      } else {
        ranged.ranges.clear()
      }
    }
    Json::null()
  },
  "supplyDocxRange": (context, input) => {
    guard context.ranged is Some(ranged) else {
      @failure.reject("invalid-operation", "DOCX source reader is unavailable")
    }
    let command : @common.BytesRequest = @common.request(input)
    ranged.ranges.supply(context.inputs, command.bytes)
    Json::null()
  },
  "beginDocxStream": (context, _input) => context.begin_docx_stream(),
  "pullDocxStream": (context, _input) => context.pull_docx_stream(),
  "cancelDocxStream": (context, _input) => context.cancel_docx_stream(),
  "rasterHeaderDocx": (context, input) => {
    @common.office_upload_header(
      context.inputs,
      input,
      @model.ImageInputBytes,
      @model.verifies_upload_raster,
    )
  },
  "inputLimits": (_context, _input) => {
    let limits : DocxInputLimits = {
      fontBytes: @layout.FontInputBytes,
      exportBytes: @layout.ExportBytes,
      imageBytes: @model.ImageInputBytes,
      rgbaBytes: @layout.ImageBytes,
      inkPoints: @model.InkStrokePoints,
      markupSourceUnits: @model.MarkupSourceUnits,
      clipboardFragmentUnits: @model.ClipboardFragmentUnits,
      textCommandUnits: @model.TextCommandUnits,
      revisionEntries: @model.RevisionEntries,
    }
    ToJson::to_json(limits)
  },
  "shape": (context, input) => {
    let command : ShapeRequest = @common.request(input)
    guard command.size is Number(size, ..) else {
      @failure.reject("invalid-operation", "Invalid font size")
    }
    context.probe.shape(command.text, size, command.language).to_json()
  },
  "createDocx": (context, input) => {
    let budget : @common.RequestArchiveBudget = @common.request(
      context.require_unopened(input),
    )
    context.accept_docx(@model.Session::create(budget.value))
  },
  "openDocx": (context, input) => {
    ignore(context.require_unopened(input))
    let command : OpenRequest = @common.request(input)
    let budget : @archive.Budget = command.budget.value
    context.accept_docx(
      @model.Session::open(
        context.inputs.read(
          command.bytes,
          @archive.fit_budget_i32(
            budget.file_bytes.min(budget.retained_bytes.to_int64()),
          ),
        ),
        budget,
        password?=command.password,
      ),
    )
  },
}
