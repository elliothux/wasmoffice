///|
let operation_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  let handlers = reading_handlers.copy()
  for
    domain in [
      page_handlers, annotation_handlers, field_handlers, object_handlers, conversion_handlers,
      redaction_handlers, p26_p28_handlers, p31_p35_handlers, p36_handlers, p40_handlers,
      p41_handlers, p43_object_handlers,
    ] {
    for name, handler in domain {
      handlers[name] = handler
    }
  }
  handlers
}

///|
struct Context {
  recovery : @common.RecoveryCursor
  probe : @layout.TextProbe
  output : @common.OutputBytes
  mut inputs : @common.InputBytes
  outlines : @common.OutlineDelta
  domains : @common.DomainDelta
  candidates : @common.CandidateCache
  templates : Array[PdfTemplateEntry]
  mut next_template_id : Int32
  mut pdf : @sdk_host.PdfHost?
  mut ranged : @common.RangeInput?
  mut range_save : @model.PdfRangeSave?
  mut source_candidate : PdfSource?
  mut closed : Bool
  images : @layout.Images
}

///|
pub fn new_context() -> Context {
  {
    recovery: @common.RecoveryCursor::new(),
    probe: @layout.TextProbe::new(),
    output: @common.OutputBytes::new(),
    inputs: @common.abi_new_inputs(),
    outlines: @common.OutlineDelta::new(),
    domains: @common.DomainDelta::new(),
    candidates: @common.CandidateCache::new(),
    templates: [],
    next_template_id: 1,
    pdf: None,
    ranged: None,
    range_save: None,
    source_candidate: None,
    closed: false,
    images: @layout.Images::new(),
  }
}

///|
pub fn call(
  context : Context,
  input : String,
  inputs~ : @common.InputBytes? = None,
) -> String {
  let previous = context.inputs
  if inputs is Some(inputs) {
    context.inputs = inputs
  }
  defer {
    context.inputs = previous
  }
  context.output.clear()
  @common.encoded_response(() => {
    errdefer context.output.clear()
    guard !context.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let request = parse_request(input)
    let command : @common.OperationRequest = @common.request(request)
    let operation = command.operation
    if @common.is_recovery_step(operation) {
      guard context.pdf is Some(host) else {
        @failure.reject("session-required", "Open a document before recovery")
      }
      let point = context.recovery.step(operation, request, host.revision())
      return point.stringify()
    }
    if lifecycle_handlers.get(operation) is Some(handler) {
      return handler(context, request)
    }
    if operation_handlers.get(operation) is Some(handler) {
      guard context.pdf is Some(host) else {
        @failure.reject("session-required", "Open a PDF first")
      }
      let result = handler(context, host.model(), request) catch {
        @failure.Failure(code="pdf-work-pending", ..) as error => {
          if context.ranged is Some(ranges) {
            ranges.clear()
          }
          raise error
        }
        @failure.Failure(code="source-range-required", ..) as error =>
          raise error
        error => {
          host.clear_extract_progress()
          raise error
        }
      }
      if context.ranged is Some(ranges) {
        ranges.require_ranges()
        ranges.clear()
      }
      return result
    }
    guard context.pdf is Some(_) else {
      @failure.reject("session-required", "Open a PDF first")
    }
    @failure.reject("invalid-operation", "Unknown PDF operation")
  })
}

///|
pub fn add_font(
  context : Context,
  input : FixedArray[Byte],
  identity : String,
) -> String {
  response(() => {
    guard !context.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let index = context.probe.add_font(
      input.unsafe_reinterpret_as_bytes(),
      identity,
    )
    if context.pdf is Some(host) {
      host.model().invalidate()
    }
    { "font": index }
  })
}

///|
pub fn close(context : Context) -> Unit {
  if context.closed {
    return
  }
  context.closed = true
  context.output.clear()
  context.outlines.clear()
  context.domains.clear()
  context.candidates.clear()
  context.templates.clear()
  context.probe.close()
  if context.pdf is Some(host) {
    host.close()
  }
  context.pdf = None
  context.clear_pdf_ranges()
  context.source_candidate = None
  context.images.clear()
}

///|
pub fn take_output(context : Context, slot : Int32) -> Bytes? {
  context.output.take(slot)
}
