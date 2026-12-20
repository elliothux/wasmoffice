///|
#derive(@json.FromJson)
priv struct OpenRequest {
  budget : @common.RequestArchiveBudget
  randomSeed : @common.RequestInt
  date : String?
}

///|
#derive(@json.FromJson)
priv struct DelimitedOptionsRequest {
  numbers : Bool
  dates : Bool
  formulas : Bool
}

///|
#derive(@json.FromJson)
priv struct ImportRequest {
  budget : @common.RequestArchiveBudget
  randomSeed : @common.RequestInt
  date : String?
  delimiter : String
  options : DelimitedOptionsRequest
}

///|
fn xlsx_open_request(
  context : Context,
  input : Json,
) -> Unit raise @failure.Failure {
  guard context.xlsx is None else {
    @failure.reject("invalid-operation", "A document session is already open")
  }
  guard input is { "budget": _, .. } else {
    @failure.reject("invalid-budget", "Explicit budget is required")
  }
}

///|
fn Context::accept_xlsx(
  self : Context,
  candidate : @model.Session,
) -> Json raise @failure.Failure {
  errdefer candidate.close()
  let result = candidate.query()
  self.xlsx = Some(candidate)
  result
}

///|
let lifecycle_handlers : Map[
  String,
  (Context, Json) -> Json raise @failure.Failure,
] = {
  "inputLimits": (_context, _input) => {
    let limits : XlsxInputLimits = {
      fontBytes: @layout.FontInputBytes,
      exportBytes: @layout.ExportBytes,
      drawingFragmentUnits: @model.DrawingFragmentUnits,
      imageBytes: @model.ImageInputBytes,
      rgbaBytes: @layout.ImageBytes,
      delimitedBytes: @model.DelimitedInputBytes,
      externalWorkbookBytes: @model.ExternalWorkbookBytes,
    }
    ToJson::to_json(limits)
  },
  "budget": (_context, _input) => archive_budget(),
  "fileBudgetXlsx": (_context, _input) => {
    archive_budget(budget=@archive.Budget::range_file())
  },
  "startXlsxReader": (context, input) => {
    @archive.start_reader_metrics()
    context.start_xlsx_reader(input)
  },
  "readerMetricsXlsx": (context, _input) => {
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
  "indexXlsxReader": (context, _input) => context.index_xlsx_reader(),
  "targetXlsxReader": (context, input) => context.target_xlsx_reader(input),
  "cancelXlsxRange": (context, _input) => {
    if context.ranged is Some(ranged) {
      if context.xlsx is None {
        ranged.close()
        context.ranged = None
      } else {
        ranged.ranges.clear()
      }
    }
    Json::null()
  },
  "supplyXlsxRange": (context, input) => {
    guard context.ranged is Some(ranged) else {
      @failure.reject("invalid-operation", "XLSX source reader is unavailable")
    }
    let command : @common.BytesRequest = @common.request(input)
    ranged.ranges.supply(context.inputs, command.bytes)
    Json::null()
  },
  "beginXlsxStream": (context, _input) => context.begin_xlsx_stream(),
  "pullXlsxStream": (context, _input) => context.pull_xlsx_stream(),
  "cancelXlsxStream": (context, _input) => context.cancel_xlsx_stream(),
  "createXlsx": (context, input) => {
    xlsx_open_request(context, input)
    let command : OpenRequest = @common.request(input)
    let seed = context.inputs.read(command.randomSeed, 32)
    context.accept_xlsx(
      @model.Session::create(
        command.budget.value,
        date=command.date,
        random_seed=Some(seed),
      ),
    )
  },
  "openXlsx": (context, input) => {
    xlsx_open_request(context, input)
    let command : OpenRequest = @common.request(input)
    let budget : @archive.Budget = command.budget.value
    let seed = context.inputs.read(command.randomSeed, 32)
    let source : @common.BytesRequest = @common.request(input)
    context.accept_xlsx(
      @model.Session::open(
        context.inputs.read(
          source.bytes,
          @archive.fit_budget_i32(
            budget.file_bytes.min(budget.retained_bytes.to_int64()),
          ),
        ),
        budget,
        date=command.date,
        random_seed=Some(seed),
      ),
    )
  },
  "importXlsxDelimited": (context, input) => {
    xlsx_open_request(context, input)
    let command : ImportRequest = @common.request(input)
    let budget : @archive.Budget = command.budget.value
    let seed = context.inputs.read(command.randomSeed, 32)
    let source : @common.BytesRequest = @common.request(input)
    context.accept_xlsx(
      @model.Session::import_delimited(
        context.inputs.read(
          source.bytes,
          @archive.fit_budget_i32(
            budget.file_bytes
            .min(budget.retained_bytes.to_int64())
            .min(@model.DelimitedInputBytes.to_int64()),
          ),
        ),
        command.delimiter,
        budget,
        numbers=command.options.numbers,
        dates=command.options.dates,
        formulas=command.options.formulas,
        date=command.date,
        random_seed=Some(seed),
      ),
    )
  },
}
