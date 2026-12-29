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
  font_pull : @common.FontPullState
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
    font_pull: @common.FontPullState::new(),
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
fn dispatch_pdf(
  context : Context,
  operation : String,
  request : Json,
) -> String raise @failure.Failure {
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
      @failure.Failure(code="source-range-required", ..) as error => raise error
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
}

///|
fn current_revision(context : Context) -> Int32 {
  match context.pdf {
    Some(host) => host.revision() catch { _ => -1 }
    None => -1
  }
}

///|
fn execute_business(
  context : Context,
  operation : String,
  request : Json,
  inputs : @common.InputBytes,
) -> (String, Bool, Bool) {
  let previous = context.inputs
  context.inputs = inputs
  defer {
    context.inputs = previous
  }
  let rev_before = current_revision(context)
  try {
    let payload = dispatch_pdf(context, operation, request)
    let rev_after = current_revision(context)
    (@common.encoded_response(() => payload), rev_after != rev_before, false)
  } catch {
    @failure.Failure(code~, ..) as error => {
      let rev_after = current_revision(context)
      let committed = rev_after != rev_before
      if !committed {
        context.output.clear()
      }
      (response(() => raise error), committed, code == "missing-font")
    }
  }
}

///|
pub fn call(
  context : Context,
  input : String,
  inputs~ : @common.InputBytes? = None,
) -> String {
  let previous = context.inputs
  let active_inputs = match inputs {
    Some(value) => {
      context.inputs = value
      value
    }
    None => previous
  }
  defer {
    context.inputs = previous
  }
  if context.closed {
    return response(() => @failure.reject("closed-session", "Session is closed"))
  }
  let request = parse_request(input) catch {
    @failure.Failure(..) as error => return response(() => raise error)
  }
  let command : @common.OperationRequest = @common.request(request) catch {
    @failure.Failure(..) as error => return response(() => raise error)
  }
  let operation = command.operation
  if @common.preserves_output_on_font_control(operation) {
    return response(() => {
      context.font_pull.handle_control(
        context.probe,
        active_inputs,
        operation,
        request,
        () => {
          if context.pdf is Some(host) {
            host.model().invalidate() catch {
              _ => ()
            }
          }
        },
      )
    })
  }
  if operation == "resumeFontOperation" {
    return context.font_pull.resume_op(
      context.probe,
      request,
      () => context.output.clear(),
      (req, saved_inputs) => {
        let cmd : @common.OperationRequest = @common.request(req) catch {
          @failure.Failure(..) as error =>
            return (response(() => raise error), false, false)
        }
        execute_business(context, cmd.operation, req, saved_inputs)
      },
      () => {
        let (wire, _, missing_font) = execute_business(
          context,
          "queryPdf",
          { "operation": "queryPdf" },
          @common.abi_new_inputs(),
        )
        (wire, missing_font)
      },
    )
  }
  context.output.clear()
  context.probe.clear_pending_requests()
  let (wire, committed, missing_font) = execute_business(
    context, operation, request, active_inputs,
  )
  if !context.probe.pending_requests.is_empty() &&
    !@common.is_retryable_host_suspension(wire) {
    let saved = if committed && !missing_font { Some(wire) } else { None }
    return context.font_pull.capture_pending(
      context.probe,
      request,
      active_inputs,
      committed~,
      saved,
      () => context.output.clear(),
    )
  }
  wire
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
  context.font_pull.close(context.probe)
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
