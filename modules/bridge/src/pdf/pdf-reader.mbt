///|
priv struct PdfSource {
  reader : @model.PdfRangeReader
  ranges : @common.RangeInput
}

///|
fn Context::start_pdf_reader(
  self : Context,
  input : Json,
) -> String raise @failure.Failure {
  let command : @proto.StartPdfReaderRequest = @common.request(input)
  let ranges = @common.RangeInput::new()
  let reader = @model.PdfRangeReader::new(
    command.size.value,
    (offset, length) => ranges.read(offset.to_int64(), length),
    pdf_budget_value(command.budget),
  )
  self.source_candidate = Some({ reader, ranges, })
  "null"
}

///|
fn Context::open_pdf_reader(self : Context) -> String raise @failure.Failure {
  guard self.source_candidate is Some(source) else {
    @failure.reject("invalid-operation", "PDF source reader is unavailable")
  }
  let session = source.reader.open_preview()
  let output = self.replace_pdf(
    @sdk_host.PdfHost::from_model(session, self.probe),
  )
  source.ranges.clear()
  self.ranged = Some(source.ranges)
  self.source_candidate = None
  output
}

///|
fn Context::supply_pdf_range(
  self : Context,
  input : Json,
) -> String raise @failure.Failure {
  let ranges = if self.source_candidate is Some(candidate) {
    Some(candidate.ranges)
  } else {
    self.ranged
  }
  guard ranges is Some(ranges) else {
    @failure.reject("invalid-operation", "PDF source reader is unavailable")
  }
  let command : @common.SupplyRangeRequest = @common.request(input)
  ranges.supply(self.inputs, command.bytes.slot)
  "null"
}

///|
fn Context::cancel_pdf_range(self : Context) -> String {
  if self.source_candidate is Some(candidate) {
    candidate.ranges.clear()
    self.source_candidate = None
  } else if self.ranged is Some(ranges) {
    ranges.clear()
    if self.pdf is Some(host) {
      host.model().cancel_preview_read() catch {
        _ => ()
      }
    }
  }
  "null"
}

///|
fn Context::clear_pdf_ranges(self : Context) -> Unit {
  if self.ranged is Some(ranges) {
    ranges.clear()
  }
  self.ranged = None
  self.range_save = None
}
